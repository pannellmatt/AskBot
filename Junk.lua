-- Junk.lua
-- Sells junk when you open a merchant: grey items, and weapons and armour you can't use or have
-- outgrown, unless the auction house pays clearly more. The first 12 sell by themselves (the
-- merchant's buyback holds 12); a [sell] link in chat sells the next 12.

local _, AskBot = ...
local Out = AskBot.Out
local GREY, say, makeLink = Out.GREY, Out.say, Out.makeLink
local askerClass, askerLevel = Out.askerClass, Out.askerLevel
local itemLinkText = AskBot.Quests.itemLinkText
local isGear, beatsWorn = AskBot.GearAnswers.isGear, AskBot.GearAnswers.beatsWorn

local Junk = {}
AskBot.Junk = Junk

Junk.BUYBACK = 12          -- the merchant's buyback slots
Junk.AH_CUT = 0.05         -- the AH's cut of a sale (confirmed on Forever)
Junk.AH_RATIO = 1.5        -- keep for the AH only if it pays this many times the vendor price...
Junk.AH_MARGIN = 100       -- ...and at least this much more (1s), per item
Junk.LOW_LEVELS = 5        -- "outgrown": needs 5+ levels below yours and doesn't beat what you wear
Junk.LOW_CONSUMABLE = 10   -- food and drink needing 10+ levels below yours (Haunch of Meat, 5, at 15)

local POOR, EPIC = 0, 4
local QUEST_CLASS = 12
local WEAPON_CLASS, FISHING_POLE, CONSUMABLE_CLASS, FOOD_AND_DRINK, RARE = 2, 20, 0, 5, 3

-- Profession tools: never junk, even though some are weapons (Mining Pick, Blacksmith Hammer).
Junk.TOOLS = {
    [2901] = true,  -- Mining Pick
    [5956] = true,  -- Blacksmith Hammer
    [7005] = true,  -- Skinning Knife
    [6219] = true,  -- Arclight Spanner
    [10498] = true, -- Gyromatic Micro-Adjustor
    [4471] = true,  -- Flint and Tinder
    [9149] = true,  -- Philosopher's Stone
    [6218] = true, [6339] = true, [11130] = true, [11145] = true, [16207] = true, -- Runed enchanting rods
    [6256] = true, [6365] = true, [6366] = true, [6367] = true, [12225] = true, [19022] = true, [19970] = true, -- fishing poles
}

local function containerApi()
    local C = C_Container
    return (C and C.GetContainerNumSlots) or GetContainerNumSlots, (C and C.GetContainerItemID) or GetContainerItemID,
        (C and C.GetContainerItemInfo) or GetContainerItemInfo, (C and C.UseContainerItem) or UseContainerItem
end

local function slotLink(bag, slot)
    local f = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
    return f and f(bag, slot) or nil
end

local function itemInfo(id)
    local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if f then return f(id) end
end

-- Hunters keep meat for their pet, whatever its level or quality. The game doesn't say what an
-- item's pet food type is (QuestieDB has no foodType on Forever), so go by its name.
-- Only meat words: animal names ("Wolf Fang", "Bear Claw") would keep vendor trash too.
Junk.MEAT_WORDS = { "meat", "jerky", "haunch", "mutton", "steak", "rib", "ribs", "flank", "chop",
    "bacon", "sausage", "venison", "tenderloin", "loin", "shank", "brisket", "ham", "flesh",
    "drumstick", "snout", "liver", "kabob", "sirloin", "pork", "sliders", "bites", "slice" }

local function isMeat(id)
    local name = itemInfo(id)
    name = name and name:lower()
    if not name then return false end
    for _, w in ipairs(Junk.MEAT_WORDS) do
        if name:find("%f[%a]" .. w .. "%f[%A]") or name:find("%f[%a]" .. w .. "s%f[%A]") then return true end
    end
    return false
end
Junk.IsMeat = isMeat

--- Is the item in this bag slot soulbound? (It can't go on the AH then.)
local function slotBound(bag, slot)
    if not (C_Item and C_Item.IsBound and ItemLocation and ItemLocation.CreateFromBagAndSlot) then return nil end
    local ok, bound = pcall(function() return C_Item.IsBound(ItemLocation:CreateFromBagAndSlot(bag, slot)) end)
    return ok and bound or nil
end

--- Stack count, whether the slot is locked and whether it's soulbound, from either the table or
--- the old multi-value API.
local function slotInfo(getInfo, bag, slot)
    local a, b, c = getInfo(bag, slot)
    if type(a) == "table" then
        local bound = a.isBound
        if bound == nil then bound = slotBound(bag, slot) end
        return a.stackCount or 1, a.isLocked, bound
    end
    return b or 1, c, slotBound(bag, slot)
end

--- Utility gear is never sold, whatever the settings: a "Use:" line (engineering gadgets), an
--- "Equip:" effect that isn't for fighting (fishing hats, Carrot on a Stick, riding gloves), or no
--- stat any spec in the game scores (charms whose effects are text). Outgrown gear with a
--- resistance on it is kept the same way (junkReason).
--- Every class's weights, not just yours: a mage's specs give weapon DPS no weight.
local function isUtility(id, link)
    local G = AskBot.Gear
    if G.HasUse(link or id) then return true end
    for _, specs in pairs(G.SPECS) do
        for _, spec in ipairs(specs) do
            local score = G.Score(link or id, spec.weights)
            if score == nil or score > 0 then return false end
        end
    end
    return true
end

local gearReason

--- Why item `id` is junk ("grey", "unusable", "outgrown") or nil, and "utility" as a second
--- value for gear that would be sold but is kept because of what it does. Load the item first (Gear.Load).
local function junkReason(id, quality, ctx, link)
    if Junk.TOOLS[id] then return nil end
    local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, _, _, classID, subClassID = f and f(id)
    classID = classID or select(12, itemInfo(id))
    if classID == WEAPON_CLASS and subClassID == FISHING_POLE then return nil end
    if ctx.classFile == "HUNTER" and classID ~= WEAPON_CLASS and not isGear(id) and isMeat(id) then return nil end
    if quality == POOR then return AskBot.Option("junkGrey") and "grey" or nil end
    if classID == CONSUMABLE_CLASS then
        -- Food and drink only (potions, stones, scrolls and bandages stay), and only with a level
        -- requirement: without one there's no telling if it's outgrown.
        subClassID = subClassID or select(13, itemInfo(id))
        if subClassID ~= FOOD_AND_DRINK then return nil end
        local req = select(5, itemInfo(id)) or 0
        return (AskBot.Option("junkFood") and quality and quality < RARE and req > 0
            and req + Junk.LOW_CONSUMABLE <= ctx.level) and "low consumable" or nil
    end
    if not quality or quality >= EPIC or not isGear(id) or not AskBot.Option("junkGear") then return nil end
    local reason = gearReason(id, ctx)
    if reason and isUtility(id, link) then return nil, "utility" end
    -- Outgrown resistance gear is a set kept for a fight, not junk (gear you can't wear still sells).
    if reason == "outgrown" and AskBot.Gear.HasResistance(link or id) then return nil, "utility" end
    return reason
end

gearReason = function(id, ctx)
    local G = AskBot.Gear
    local req
    -- Kept if it beats what you wear for any of your class's specs (off-spec gear counts).
    for _, spec in ipairs(ctx.specs) do
        local r = G.Compare(id, spec, ctx.classFile, ctx.level)
        if not r.group then
            return (r.cannot and r.cannot ~= "") and "unusable" or nil
        end
        -- A weapon (or shield, mail, plate) whose skill you haven't trained yet: kept, it's
        -- what you'll level the skill with once you train it.
        if r.needs and r.needs:find("^train ") then return nil end
        local wearing = r.currentLink and r.currentLink:find("item:" .. id .. ":", 1, true)
        if wearing or not (r.score and r.gain) or beatsWorn(r) then return nil end
        req = req or r.req
    end
    req = req or select(5, itemInfo(id)) or 0
    if req + Junk.LOW_LEVELS <= ctx.level then return "outgrown" end
end

--- Your junk: { sell = { { bag, slot, id, count, value } }, ah = { { id, ah, vendor } },
--- unpriced = { id } }. `value` is the vendor price of the whole stack.
function Junk.Scan(ids)
    local numSlots, itemId, getInfo = containerApi()
    local G = AskBot.Gear
    local classFile, level = askerClass(), askerLevel()
    local ctx = { classFile = classFile, level = level, spec = G.Spec(classFile, {}), specs = {} }
    -- Keep gear that's an upgrade for any of your class's specs, or (setting off) only yours.
    if AskBot.Option("junkOffSpec") then
        for _, s in ipairs(G.SPECS[classFile] or {}) do ctx.specs[#ctx.specs + 1] = s end
    end
    if #ctx.specs == 0 then ctx.specs[1] = ctx.spec end
    local out, seenAh, seenUnpriced = { sell = {}, ah = {}, unpriced = {}, utility = {} }, {}, {}
    local P = AskBot.Prices
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, (numSlots(bag) or 0) do
            local id = itemId(bag, slot)
            if id then
                local _, _, quality, _, _, _, _, _, _, _, vendor, classID = itemInfo(id)
                local count, locked, bound = slotInfo(getInfo, bag, slot)
                local link = slotLink(bag, slot)
                local reason, kept
                if vendor and vendor > 0 and classID ~= QUEST_CLASS and not locked
                    and (not AskBot.Data.startItems or not AskBot.Data.startItems[id]) and ctx.spec then
                    reason, kept = junkReason(id, quality, ctx, link)
                end
                if kept == "utility" and not seenUnpriced[id] then
                    seenUnpriced[id] = true; out.utility[#out.utility + 1] = id
                end
                if reason then
                    -- Soulbound items can't be auctioned: vendor them whatever the AH says.
                    -- Random suffix gear ("of Strength") at that suffix's price, not every suffix's.
                    local key = P and P.SuffixKey and P.SuffixKey(link) or id
                    -- Its typical price when known, not today's lowest: you can list it once a cheap one
                    -- has gone. Bard's Trousers of the Bear (2026-12-07): one listing at 8s among 9,
                    -- 13s-27s typical, sold for 38s; the 8s made it look like vendor junk (5s 25c).
                    local ah
                    if not bound and P then
                        local sale, typical
                        if P.SaleOf then sale, typical = P.SaleOf(id, link) else sale, typical = P.Sale(id) end
                        ah = typical or sale
                    end
                    local net = ah and math.floor(ah * (1 - Junk.AH_CUT))
                    if net and net >= vendor * Junk.AH_RATIO and net - vendor >= Junk.AH_MARGIN then
                        if not seenAh[key] then seenAh[key] = true; out.ah[#out.ah + 1] = { id = id, link = link, ah = net, vendor = vendor } end
                    elseif not net and not bound and quality and quality >= 2 then
                        -- A green or blue with no AH price: could be worth a lot, so keep it.
                        if not seenUnpriced[id] then seenUnpriced[id] = true; out.unpriced[#out.unpriced + 1] = id end
                    else
                        out.sell[#out.sell + 1] = { bag = bag, slot = slot, id = id, count = count, value = vendor * count, reason = reason }
                    end
                end
            end
        end
    end
    return out
end

local function merchantOpen()
    return MerchantFrame and MerchantFrame.IsShown and MerchantFrame:IsShown()
end

local function total(list, from, to)
    local sum = 0
    for i = from, math.min(to, #list) do sum = sum + list[i].value end
    return sum
end

local function itemList(ids, max)
    local parts = {}
    for i, id in ipairs(ids) do
        if i > max then parts[#parts + 1] = GREY .. "+" .. (#ids - max) .. "|r"; break end
        parts[#parts + 1] = itemLinkText(id)
    end
    return table.concat(parts, ", ")
end

--- Sells up to 12 of `list` (still in the same slots), says what sold, and offers the rest.
local function sellBatch(list)
    if not merchantOpen() then return say(GREY .. "Open a merchant first.|r") end
    local _, itemId, _, use = containerApi()
    if not use then return end
    local sold, money = 0, 0
    local rest, ids, units = {}, {}, {}
    local before = GetMoney and GetMoney()
    for _, e in ipairs(list) do
        if sold < Junk.BUYBACK and itemId(e.bag, e.slot) == e.id then
            use(e.bag, e.slot)
            sold, money = sold + 1, money + e.value
            if not units[e.id] then ids[#ids + 1] = e.id end
            units[e.id] = (units[e.id] or 0) + (e.count or 1)
        elseif itemId(e.bag, e.slot) == e.id then
            rest[#rest + 1] = e
        end
    end
    if sold > 0 then
        local function report()
            -- What actually came in (damaged gear sells for less than its listed price), else
            -- the listed price when the money hasn't shown up.
            local got = before and GetMoney and GetMoney() - before
            if got and got > 0 then money = got end
            -- Named on the same line: the first 4, then "+N".
            local names = {}
            for i, id in ipairs(ids) do
                if i > 4 then names[#names + 1] = GREY .. "+" .. (#ids - 4) .. "|r"; break end
                names[#names + 1] = itemLinkText(id) .. (units[id] > 1 and (" x" .. units[id]) or "")
            end
            say("Sold " .. sold .. " junk item" .. (sold == 1 and "" or "s") .. " for " .. AskBot.Prices.Format(money)
                .. ": " .. table.concat(names, ", "))
            -- The first sale ever: say why, and where to get things back.
            if AskBotDB and not AskBotDB.soldOnce then
                AskBotDB.soldOnce = true
                say(GREY .. "  (\"Sell junk at merchants\" is on in /ab options; the merchant's Buyback tab has them.)|r")
            end
        end
        if before and C_Timer and C_Timer.After then C_Timer.After(1.5, report) else report() end
    end
    if #rest > 0 then
        say("  " .. #rest .. " more for " .. AskBot.Prices.Format(total(rest, 1, #rest)) .. GREY .. " (buyback holds "
            .. Junk.BUYBACK .. ")|r " .. makeLink("sell", function() sellBatch(rest) end))
    end
end

--- On opening a merchant: sell the first 12, list what's better on the AH or has no AH price.
function Junk.OnMerchant()
    if not AskBot.Option("autoVendor") or AskBot.asker then return end
    local numSlots, itemId = containerApi()
    if not (numSlots and itemId) then return end
    local ids, seen = {}, {}
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, (numSlots(bag) or 0) do
            local id = itemId(bag, slot)
            if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    if #ids == 0 then return end
    AskBot.Gear.Load(ids, function()
        local ok, err = pcall(function()
            local junk = Junk.Scan(ids)
            if #junk.sell > 0 then sellBatch(junk.sell) end
            if #junk.ah > 0 then
                local parts = {}
                for i, e in ipairs(junk.ah) do
                    if i > 3 then parts[#parts + 1] = GREY .. "+" .. (#junk.ah - 3) .. "|r"; break end
                    parts[#parts + 1] = (e.link or itemLinkText(e.id)) .. " ~" .. AskBot.Prices.Format(e.ah)
                        .. GREY .. " (vendor " .. AskBot.Prices.Format(e.vendor) .. ")|r"
                end
                say("  Better on the AH: " .. table.concat(parts, ", "))
            end
            if #junk.unpriced > 0 or #junk.utility > 0 then
                local parts = {}
                if #junk.unpriced > 0 then parts[#parts + 1] = "no AH price yet:|r " .. itemList(junk.unpriced, 4) end
                if #junk.utility > 0 then parts[#parts + 1] = "has a use:|r " .. itemList(junk.utility, 4) end
                say("  " .. GREY .. "Kept, " .. table.concat(parts, GREY .. "; "))
            end
        end)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end)
end
