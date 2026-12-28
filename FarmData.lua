-- FarmData.lua
-- What a kill is worth, live: FarmTables.lua (mobs, spots and drops from forever-db by Fatedfr) at your auction house's prices, with
-- your own loot blended in. For FarmFinder.lua. The same rules as planner/service/AskBot.Planner.Core (Market.cs, FarmRanker.cs,
-- Guesses.cs), whose comments say why; keep them in step.

local _, AskBot = ...
local FarmData = {}
AskBot.FarmData = FarmData

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
local SOLD_SHARE, MARKET_SHARE, SLIDE, CUT, HOURS = 0.6, 0.3, 0.3, 0.05, 2 -- guesses; HOURS: farmed a day
local CHANCE_WEIGHT, COIN_WEIGHT, COUNT_WEIGHT = 100, 10, 1

local function blend(usual, weight, seen, count) return (weight * usual + count * seen) / (weight + count) end

--------------------------------------------------------------------------------------------
-- Prices: House.Stats
--------------------------------------------------------------------------------------------

local function middleLow(points, from, scan, least)
    local lows = {}
    for _, p in ipairs(points) do if p[1] > from and p[1] <= scan then lows[#lows + 1] = p[2] end end
    if #lows < least then return nil end
    table.sort(lows)
    return lows[floor(#lows / 2) + 1]
end

local function flow(points, from, scan)
    local gone, first, last, n = 0, nil, nil, 0
    for _, p in ipairs(points) do
        if p[1] > from and p[1] <= scan then
            if last then gone = gone + max(0, (last[4] or 0) - (p[4] or 0)) end
            first, last, n = first or p, p, n + 1
        end
    end
    return gone, n > 1 and (last[1] - first[1]) / DAY or 0, n
end

--- What an item sells for and how many a day, from { { time, lowest, middle, quantity }, ... }, oldest first.
--- nil: no price. A day's sales of 0: too little history to trust.
function FarmData.Stats(points, scan)
    local now
    for _, p in ipairs(points) do if p[1] <= scan and (not now or p[1] > now[1]) then now = p end end
    local gone, days, n = flow(points, scan - 7 * DAY, scan)
    if not now or n == 0 then return nil end
    local three, fortnight = middleLow(points, scan - 3 * DAY, scan, 3), middleLow(points, scan - 14 * DAY, scan, 3)
    local typical = three and fortnight and min(three, fortnight) or three or fortnight or middleLow(points, scan - 7 * DAY, scan, 1)
    local thin = n < 4 or days < 1
    local lately, part, m = flow(points, scan - DAY, scan)
    if m >= 3 and part >= 0.25 then gone, days = lately, part end
    return min(now[2], typical), thin and 0 or gone / days * SOLD_SHARE
end

--- price(id) at your auction house, from AHDB's history, and its last scan's time; nil without AHDB or a scan.
local function housePrices()
    local adb = _G.AuctionDB
    if type(adb) ~= "table" or type(adb.RecentHistory) ~= "function" or type(adb.SavedHouse) ~= "function" then return nil end
    local name = adb:PlayerHouse()
    local house = adb:SavedHouse(name)
    if type(house) ~= "table" or type(house.items) ~= "table" then return nil end
    local scan = 0
    for _, s in ipairs(house.scans or {}) do scan = max(scan, s[1] or 0) end
    if scan == 0 then return nil end
    -- Random-suffix gear is kept as "item:suffix" too: worth the middle of its suffixes' prices.
    local suffixes = {}
    for key in pairs(house.items) do
        local id = type(key) == "string" and tonumber(key:match("^(%d+):%-?%d+$"))
        if id then suffixes[id] = suffixes[id] or {}; table.insert(suffixes[id], key) end
    end
    return function(id)
        if not suffixes[id] then return FarmData.Stats(adb:RecentHistory(id, name), scan) end
        local quotes, sold = {}, 0
        for _, key in ipairs(suffixes[id]) do
            local quote, day = FarmData.Stats(adb:RecentHistory(key, name), scan)
            if quote then quotes[#quotes + 1], sold = quote, sold + day end
        end
        table.sort(quotes)
        return quotes[floor((#quotes + 1) / 2)], sold
    end, scan, name
end

--------------------------------------------------------------------------------------------
-- The tables
--------------------------------------------------------------------------------------------

local mobs, vendorSell, vendorOnly, places, decodedFrom -- places: item IDs in the tables' order

--- Every mob at its best spot, one entry for each side where they differ:
--- { id, name, min, max, respawn, xp ("level:xp,.."), map, x, y, spawns, walk (seconds to the next) }.
function FarmData.List()
    local tables = AskBot.FarmTables
    if decodedFrom == tables then return mobs end
    decodedFrom, mobs, vendorSell, vendorOnly, places = tables, {}, {}, {}, {}
    for _, row in ipairs(tables.mobs) do
        local id, name, lo, hi, respawn, coin, kills, xp, spots, skins, drops, rare =
            row:match("^(%d+)|([^|]*)|(%d+)|(%d+)|([%d.]+)|([%d.]+)|(%d+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        local loot = { coin = tonumber(coin), kills = tonumber(kills), skins = skins, drops = drops, rare = rare }
        for map, x, y, spawns, walk in spots:gmatch("(%d+),([%d.]+),([%d.]+),([%d.]+),([%d.]+)") do
            mobs[#mobs + 1] = { id = tonumber(id), name = name, min = tonumber(lo), max = tonumber(hi), respawn = tonumber(respawn), xp = xp, loot = loot,
                map = tonumber(map), x = tonumber(x), y = tonumber(y), spawns = tonumber(spawns), walk = tonumber(walk) }
        end
    end
    for _, line in ipairs(tables.items) do
        for id, copper, only in line:gmatch("(%d+):([%d?]+)(v?)") do
            id = tonumber(id)
            places[#places + 1] = id
            vendorSell[id], vendorOnly[id] = tonumber(copper) or false, only == "v" or nil
        end
    end
    return mobs
end

--- "item:%,.." as { item, chance, .. }, read when first needed.
local function chances(loot, field)
    local list = loot[field]
    if type(list) == "string" then
        local text = list
        list = {}
        for id, chance in text:gmatch("(%d+):([%d.]+)") do list[#list + 1] = tonumber(id); list[#list + 1] = tonumber(chance) / 100 end
        for hundredths, steps in (field == "drops" and loot.rare or ""):gmatch("(%d+):([%d,]+)") do
            local at = 0
            for step in steps:gmatch("%d+") do
                at = at + tonumber(step)
                list[#list + 1] = places[at]
                list[#list + 1] = tonumber(hundredths) / 10000
            end
        end
        loot[field] = list
    end
    return list
end

--------------------------------------------------------------------------------------------
-- Value
--------------------------------------------------------------------------------------------

local price, scanned, house      -- of the last look at AHDB
local noAuction                  -- everything to the vendor, whatever the AH pays
local auction, vendor, perDrop = {}, {}, {}

--- Call before a round of Value: takes in a new scan, your new loot and prices seen since. Returns the scan's time, or nil.
--- vendorPrices: Value then counts coin and vendor prices only.
function FarmData.Refresh(vendorPrices)
    noAuction = vendorPrices
    local newPrice, scan, name = housePrices()
    if scan ~= scanned or name ~= house then auction = {} end
    price, scanned, house = newPrice, scan, name
    vendor, perDrop = {}, {}
    local farm = AskBotDB and AskBotDB.farm
    for _, l in pairs(farm and farm.loot or {}) do
        for id, i in pairs(l.i) do
            local d = perDrop[id] or { COUNT_WEIGHT, COUNT_WEIGHT }
            perDrop[id] = d
            d[1], d[2] = d[1] + i[2], d[2] + i[1]
        end
    end
    return scan
end

local function vendorPrice(id)
    if vendor[id] == nil then
        local seen = AskBotDB and AskBotDB.itemInfo and AskBotDB.itemInfo[id]
        seen = type(seen) == "table" and tonumber(seen[2]) or 0
        vendor[id] = seen > 0 and seen or vendorSell[id] or AskBot.Prices.VendorSell(id) or 0
    end
    return vendor[id]
end

--- Copper a kill of `units` of an item: the AH takes only so many a day, at a falling price, and a vendor gets the rest.
local function worth(id, units, killsADay)
    local v, s = vendorPrice(id), auction[id]
    if noAuction then return units * v end
    if s == nil then
        local quote, sold
        if price and not vendorOnly[id] then quote, sold = price(id) end
        s = quote and sold > 0 and { quote * (1 - CUT), sold * MARKET_SHARE } or false
        auction[id] = s
    end
    if not s or v >= s[1] then return units * v end
    local day = killsADay * units
    local ah = min(day, s[2])
    return (ah * s[1] * (1 - SLIDE * ah / (2 * s[2])) + (day - ah) * v) / killsADay
end

--- A chance with your own corpses blended in. Under 1% your luck says little until you've had three.
local function withYours(id, chance, own)
    if not own or own.n == 0 then return chance end
    local had = own.i[id] and own.i[id][1] or 0
    if chance < 0.01 and had < 3 then return chance end
    return blend(chance, CHANCE_WEIGHT, had / own.n, own.n)
end

--- Copper a kill of mob `m` when you kill `kph` an hour, with its skin if `skinning`, and the drops worth most, { item, copper }.
function FarmData.Value(m, kph, skinning)
    local farm = AskBotDB and AskBotDB.farm
    local own = farm and farm.loot and farm.loot[m.id]
    local copper, best, day = m.loot.coin, {}, kph * HOURS
    if own and own.n > 0 then copper = blend(copper, COIN_WEIGHT + m.loot.kills, own.c / own.n, own.n) end
    local drops = chances(m.loot, "drops")
    for i = 1, #drops, 2 do
        local id = drops[i]
        local each = perDrop[id]
        local c = worth(id, withYours(id, drops[i + 1], own) * (each and each[1] / each[2] or 1), day)
        copper = copper + c
        if c > 0 then best[#best + 1] = { id, c } end
    end
    table.sort(best, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    if skinning then
        local mine = farm and farm.skin and farm.skin[m.id]
        local skins = chances(m.loot, "skins")
        for i = 1, #skins, 2 do
            local id = skins[i]
            local had = mine and mine.i[id]
            copper = copper + worth(id, withYours(id, skins[i + 1], mine) * (had and had[1] > 0 and had[2] / had[1] or 1), day)
        end
    end
    return copper, best
end

--- What one of an item sells for now: the AH less its cut, or a vendor if that pays more. 0: nothing known. Refresh first.
function FarmData.Price(id)
    local quote = price and not vendorOnly[id] and price(id) or nil
    if not quote and not vendorOnly[id] then quote = AskBot.Prices.Auction(id) end
    return max(vendorPrice(id), quote and quote * (1 - CUT) or 0)
end

--- Everything mob `m` drops and its skins, each { item, chance, price }, and the copper a kill is worth. Refresh first.
function FarmData.Drops(m)
    local farm = AskBotDB and AskBotDB.farm
    local function read(field, own)
        local list, out = chances(m.loot, field), {}
        for i = 1, #list, 2 do out[#out + 1] = { list[i], withYours(list[i], list[i + 1], own), FarmData.Price(list[i]) } end
        return out
    end
    return read("drops", farm and farm.loot and farm.loot[m.id]), read("skins", farm and farm.skin and farm.skin[m.id]), (FarmData.Value(m, 60))
end

--- How many of an item a kill gives; nil when it's under 1 in 100.
function FarmData.PerKill(m, item)
    local drops = chances(m.loot, "drops")
    for i = 1, #drops, 2 do
        if drops[i] == item then
            local farm, each = AskBotDB and AskBotDB.farm, perDrop[item]
            local chance = withYours(item, drops[i + 1], farm and farm.loot and farm.loot[m.id])
            return chance >= 0.01 and chance * (each and each[1] / each[2] or 1) or nil
        end
    end
end
