-- Sales.lua
-- Your own auction house history, account-wide (AskBotDB.sales), for the planner's "My sales" page
-- (planner/sales.html) and "/ab sales":
--   posted    when you put an auction up (PostAuction): item, stack, buyout, deposit, duration;
--   sold      when you take the money from an "Auction successful" mail (its invoice: price, deposit, cut);
--   bought    when you take an item you won (its invoice: what you paid);
--   vendored  when something you crafted or bought is sold to a merchant (bought back: undone);
--   expired / cancelled  when you take an item back from "Auction expired" / "Auction cancelled" mail.
-- Mail is recorded when it's taken, so each one counts once, whoever takes it (you or a mail addon).

local _, AskBot = ...
local Out = AskBot.Out
local Sales = {}
AskBot.Sales = Sales
local GOLD, GREY, say = Out.GOLD, Out.GREY, Out.say

local MAX_ENTRIES = 20000 -- oldest dropped past this (years of play for most)

local function store()
    AskBotDB = AskBotDB or {}
    AskBotDB.sales = AskBotDB.sales or { v = 1, log = {} }
    return AskBotDB.sales
end

-- An error while recording goes to the error handler (BugGrabber) once, instead of vanishing.
local reported
local function report(ok, err)
    if not ok and not reported then
        reported = true
        if geterrorhandler then geterrorhandler()(err) end
    end
end

local function charName()
    local realm = GetRealmName and GetRealmName() or ""
    return (UnitName("player") or "?") .. (realm ~= "" and ("-" .. realm) or "")
end

local function now() return time and time() or os.time() end

-- "Record auction history" (option salesLog, on by default): off, nothing new is recorded.
local function recording() return AskBot.Option("salesLog") ~= false end

-- Item ids by name: from postings (the invoice names the item, not its id) and the item cache.
local function idForName(name)
    if not name or name == "" then return nil end
    local s = store()
    if s.ids and s.ids[name] then return s.ids[name] end
    local link = GetItemInfo and select(2, GetItemInfo(name))
    return link and tonumber(link:match("item:(%d+)"))
end

local function add(e)
    local s = store()
    e.t, e.c = e.t or now(), e.c or charName()
    if e.name == "" then e.name = nil end -- the game hadn't loaded it yet
    if e.name and e.id then s.ids = s.ids or {}; s.ids[e.name] = e.id end
    if not e.id then e.id = idForName(e.name) end
    s.log[#s.log + 1] = e
    while #s.log > MAX_ENTRIES do table.remove(s.log, 1) end
    return e
end
Sales.Add = add

-- "Auction expired: %s" from the game's own strings, as a pattern capturing the item name.
local function subjectPattern(fmt, fallback)
    fmt = fmt or fallback
    return "^" .. fmt:gsub("([%%%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
end
local function returnedKind(subject)
    if not subject then return nil end
    local name = subject:match(subjectPattern(_G.AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s"))
    if name then return "expired", name end
    name = subject:match(subjectPattern(_G.AUCTION_REMOVED_MAIL_SUBJECT, "Auction cancelled: %s"))
    if name then return "cancelled", name end
end

-- What a sale without a name was: the item you posted at that price each, with that deposit each. The game
-- leaves the name out of a sale's mail until it has loaded the item (20 Deadly Scopes, 2026-12-29, were
-- recorded as poniards). Two different items that fit: unknown, better than a wrong one.
local MATCH_SECONDS = 4 * 86400
local function postingFor(e)
    if not (e.price and (e.q or 0) > 0) then return nil end
    local found
    for _, p in ipairs(store().log) do
        if p.k == "posted" and p.id and p.c == e.c and p.t <= e.t and p.t > e.t - MATCH_SECONDS then
            local units = math.max(1, (p.q or 1) * (p.stacks or 1))
            local each = p.buyout and p.buyout / math.max(1, p.q or 1) or p.each
            if each and math.abs(each - e.price / e.q) < 1 and math.abs((p.deposit or 0) / units - (e.deposit or 0) / e.q) < 1 then
                if found and found.id ~= p.id then return nil end
                found = p
            end
        end
    end
    return found
end

--- At login: gives sales recorded without a name their item, and takes them out of what you have.
function Sales.NameSales()
    local s = store()
    if s.ids then s.ids[""] = nil end
    for _, e in ipairs(s.log) do
        if e.k == "sold" and e.name == "" then
            local p = postingFor(e)
            e.id, e.name = p and p.id, p and p.name
            if p and s.lots then Sales.TakeSold(e) end
        end
    end
end

-- A mail taken twice (a retry, or money then item from the same mail) counts once.
local taken = {}
local function mailKey(index, part)
    local _, _, sender, subject, _, _, daysLeft = GetInboxHeaderInfo(index)
    return table.concat({ tostring(sender), tostring(subject), string.format("%.4f", daysLeft or 0), part }, "|")
end
-- Is this the first take of mail `index`'s `part`? Two auctions of the same item won together send
-- mails alike in sender, subject and days left (10 + 10 Kingsblood, 2026-12-10: the second was
-- skipped), so the key alone can't tell them apart. The inbox can: once one is taken and gone, fewer
-- such mails are left, while a retry or a second stack of the same mail finds as many as before.
local function firstTake(index, part)
    local key = mailKey(index, part)
    local n = 0
    local total = GetInboxNumItems and GetInboxNumItems() or 0
    for i = 1, total do
        if mailKey(i, part) == key then n = n + 1 end
    end
    n = math.max(n, 1)
    local before = taken[key]
    if before and n >= before then return false end
    taken[key] = n
    return true
end

-- What mail `index` holds: the first attachment's name and id, and the count across all its
-- attachments. A purchase of more than a stack comes as one mail with several stacks attached
-- (50 Copper Bar: 20 + 20 + 10, 2026-12-07), and its invoice's price is for all of them.
local function attached(index)
    local name, itemID, total
    for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
        local n, id, _, count = GetInboxItem(index, a)
        if n then
            name, itemID = name or n, itemID or id
            if n == name then total = (total or 0) + (count or 1) end
        end
    end
    return name, itemID, total
end

-- Called as the money or item is taken from mail `index` (post-hook; see Sales.Hook).
function Sales.OnTake(index, what)
    if not (GetInboxHeaderInfo and index) or not recording() then return end
    local _, _, sender, subject, money, _, _, hasItem = GetInboxHeaderInfo(index)
    if not subject then return end
    local invoiceType, itemName, buyer, bid, buyout, deposit, cut, count
    if GetInboxInvoiceInfo then
        local r = { GetInboxInvoiceInfo(index) }
        invoiceType, itemName, buyer, bid, buyout, deposit, cut = r[1], r[2], r[3], r[4], r[5], r[6], r[7]
        -- Newer clients add (multipleSale, multipleSaleNum) after moneyDelay and etherealCut; a whole
        -- stack's sale leaves them false/nil (Forever, 2026-12-07), so the count isn't there.
        if r[10] and type(r[11]) == "number" and r[11] > 0 then count = r[11] end
    end
    if invoiceType == "seller" and what == "money" then
        if not firstTake(index, "money") then return end
        local s = store()
        if itemName == "" then itemName = nil end
        itemName = itemName or (subject:match(subjectPattern(_G.AUCTION_SOLD_MAIL_SUBJECT, "Auction successful: %s")) or ""):gsub("%s*%(%d+%)%s*$", "")
        if itemName == "" then itemName = nil end
        local id = idForName(itemName)
        -- How many sold: "(20)" in the subject if the game adds it; else your posting of that item whose
        -- deposit per auction or buyout matches the invoice; else your latest posting of it. Unknown
        -- (nil) when it was posted before AskBot recorded postings: better than a wrong 1.
        local how = count and "invoice"
        if not count then
            local n = subject:match("%((%d+)%)%s*$")
            if n then count, how = tonumber(n), "subject" end
        end
        if not count then
            local latest
            for i = #s.log, math.max(1, #s.log - 2000), -1 do
                local p = s.log[i]
                if p.k == "posted" and ((itemName and p.name == itemName) or (id and p.id == id)) then
                    local each = p.deposit and math.floor(p.deposit / math.max(1, p.stacks or 1) + 0.5)
                    if (deposit and deposit > 0 and (each == deposit or p.deposit == deposit)) or (bid and p.buyout == bid) then count, how = p.q, "posting"; break end
                    latest = latest or p
                end
            end
            if not count and latest then count, how = latest.q, "latest posting" end
        end
        if not itemName then
            local p = postingFor({ c = charName(), t = now(), q = count, price = bid, deposit = deposit })
            if p then id, itemName = p.id, p.name end
        end
        local e = add({ k = "sold", id = id, name = itemName, q = count, qs = how, price = bid, deposit = deposit or 0, cut = cut or 0,
            net = (money or 0) > 0 and money or ((bid or 0) - (cut or 0) + (deposit or 0)), buyer = buyer })
        Sales.TakeSold(e)
        return e
    elseif invoiceType == "buyer" and what == "item" and hasItem then
        if not firstTake(index, "item") then return end
        local name, itemID, n = attached(index)
        local e = add({ k = "bought", id = itemID, name = name or itemName, q = n or count or 1, price = bid, seller = buyer })
        Sales.AddLot(e)
        return e
    elseif what == "item" and hasItem then
        local kind, subjName = returnedKind(subject)
        if not kind then return end
        if not firstTake(index, "item") then return end
        local name, itemID, n = attached(index)
        return add({ k = kind, id = itemID, name = name or subjName, q = n or 1 })
    end
end

-- Crafts, for what the products you sell cost you: each craft's reagents at their typical AH price
-- (or the vendor's, for vendor mats) when you made it. That's what the mats were worth, gathered or
-- bought. Crafts of one item by one character within 10 minutes share an entry ("Create All").
local MERGE_SECONDS = 600
-- The product's item name (sales match on it): "Bronze Bar", not the recipe's "Smelt Bronze".
local function productName(c)
    local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(c.item)
    if not n and GetItemInfo then n = GetItemInfo(c.item) end
    if not n and ItemDB and ItemDB.name then n = ItemDB.name(c.item) end
    return n or c.name
end
-- Mats bought on the AH or crafted, oldest first, per item: { q, each, t }. A craft uses them up
-- first, at what they cost you (Swiftthistle bought at 10s 73c during a spike, not its usual 6s;
-- Bronze Bars smelted from bought bars, into poniards); mats with none left (gathered, or bought
-- long ago) are valued at their usual price.
local LOT_SECONDS = 30 * 86400
local seedLots
local function lotsFor(id)
    local s = store()
    s.lots = s.lots or {}
    local l = s.lots[id]
    if not l then l = {}; s.lots[id] = l end
    local cutoff = now() - LOT_SECONDS
    while l[1] and (l[1].t or 0) < cutoff do table.remove(l, 1) end
    return l
end
--- Adds a purchase ("bought" entry) to the mats bought on the AH.
function Sales.AddLot(e)
    if not recording() then return end
    -- The first purchase seen builds the list from the history, which already holds this one.
    if not store().lots then return seedLots() end
    local id = e and (e.id or idForName(e.name))
    if not (id and e.price and (e.q or 0) > 0) then return end
    local l = lotsFor(id)
    l[#l + 1] = { q = e.q, each = e.price / e.q, t = e.t or now() }
end
--- Adds `n` crafted items at `each` (what their mats cost) to the list.
local function addMade(id, n, each)
    if not (id and n and n > 0 and each) then return end
    local l = lotsFor(id)
    local last = l[#l]
    if last and last.made and math.abs(last.each - each) < 0.5 then last.q = last.q + n; last.t = now(); return end
    l[#l + 1] = { q = n, each = each, t = now(), made = true }
end
--- Uses up to `n` of item `id` from the purchases: what they cost, and how many there were.
local function takeLots(id, n)
    local l, paid, got = lotsFor(id), 0, 0
    while n > got and l[1] do
        local lot = l[1]
        local use = math.min(lot.q, n - got)
        paid, got, lot.q = paid + use * lot.each, got + use, lot.q - use
        if lot.q <= 0 then table.remove(l, 1) end
    end
    if not next(l) then store().lots[id] = nil end
    return paid, got
end
--- A sale takes what sold out of what you had, oldest first: Kingsblood bought cheap and resold
--- (2026-12-17) stayed in the list, and the next week's elixirs were costed at its 2s 90c.
function Sales.TakeSold(e)
    if not (e and recording()) then return end
    local id = e.id or idForName(e.name)
    if not (id and (e.q or 0) > 0) then return end
    if not store().lots then return seedLots() end -- the history already holds this sale
    takeLots(id, e.q)
end
--- Builds the purchases from the history once: what was bought, less what crafts and sales have used since.
function seedLots()
    local s = store()
    if s.lots then return end
    s.lots = {}
    local bySpell = AskBot.Crafts.bySpell or {}
    for _, e in ipairs(s.log) do
        if e.k == "bought" then Sales.AddLot(e)
        elseif e.k == "sold" then
            local id = e.id or idForName(e.name)
            if id and (e.q or 0) > 0 then takeLots(id, e.q) end
        elseif e.k == "vendored" then takeLots(e.id, e.q)
        elseif e.k == "crafted" and e.spell and bySpell[e.spell] then
            local c = bySpell[e.spell]
            local casts = math.floor((e.q or 0) / math.max(1, c.made or 1) + 0.5)
            for _, r in ipairs(c.reagents) do takeLots(r.id, r.count * casts) end
            if e.cost and (e.q or 0) > 0 and not e.missing then
                local l = lotsFor(e.id)
                l[#l + 1] = { q = e.q, each = e.cost / e.q, t = e.t, made = true }
            end
        end
    end
end
Sales.SeedLots = seedLots

--------------------------------------------------------------------------------------------
-- Sold to a merchant: only what you crafted or bought (the rest was never counted as yours).
--------------------------------------------------------------------------------------------

local function unitsHeld(id)
    local n = 0
    for _, l in ipairs(store().lots and store().lots[id] or {}) do n = n + l.q end
    return n
end

local function vendorPays(id)
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not info then return nil end
    local name, _, _, _, _, _, _, _, _, _, price = info(id)
    return price, name
end

local VENDOR_MERGE = 600
--- `q` of item `id` went to a merchant. Returns the entry, or nil when it isn't something you made or bought.
function Sales.OnVendored(id, q)
    if not recording() or not id or (q or 0) <= 0 then return end
    if not store().lots then seedLots() end
    if unitsHeld(id) == 0 then return end
    local price, name = vendorPays(id)
    local cost, got = takeLots(id, q)
    local value = (price or 0) * q
    local s, who, t = store(), charName(), now()
    local last = s.log[#s.log]
    if last and last.k == "vendored" and last.id == id and last.c == who and t - last.t <= VENDOR_MERGE then
        last.q, last.price, last.net, last.cost, last.got, last.t = last.q + q, last.price + value, last.net + value, last.cost + cost, last.got + got, t
        return last
    end
    return add({ k = "vendored", id = id, name = name, q = q, price = value, net = value, cost = cost, got = got })
end

--- Bought back: takes it off this character's latest sales of it to a merchant, and gives you the item again.
function Sales.OnBuyback(id, q)
    local s, who, t = store(), charName(), now()
    for i = #s.log, 1, -1 do
        local e = s.log[i]
        if q <= 0 or e.t < t - 3600 then return end
        if e.k == "vendored" and e.id == id and e.c == who then
            local n = math.min(q, e.q)
            local each, mine = e.cost / math.max(1, e.got), math.min(n, e.got)
            if mine > 0 then
                local l = lotsFor(id)
                table.insert(l, 1, { q = mine, each = each, t = t })
            end
            e.price, e.net = e.price * (e.q - n) / e.q, e.net * (e.q - n) / e.q
            e.q, e.got, e.cost, q = e.q - n, e.got - mine, e.cost - mine * each, q - n
            if e.q <= 0 then table.remove(s.log, i) end
        end
    end
end

-- The bags and the merchant's buyback list as they were before the last change: by the time a hook runs, the
-- item may be gone.
local bags, buyback, atMerchant, held = {}, {}, false, nil
local leaving = {}
local function readSlot(bag, slot)
    local C = C_Container
    local getId, getInfo = (C and C.GetContainerItemID) or GetContainerItemID, (C and C.GetContainerItemInfo) or GetContainerItemInfo
    local id = getId and getId(bag, slot)
    if not id then return nil end
    local info, count = getInfo(bag, slot)
    return { id = id, q = type(info) == "table" and info.stackCount or count or 1 }
end
local function readMerchant()
    local slots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
    if not slots then return end
    bags, buyback = {}, {}
    for bag = 0, 5 do
        bags[bag] = {}
        for slot = 1, slots(bag) or 0 do bags[bag][slot] = readSlot(bag, slot) end
    end
    for i = 1, GetNumBuybackItems and GetNumBuybackItems() or 0 do
        local link = GetBuybackItemLink and GetBuybackItemLink(i)
        buyback[i] = { id = link and tonumber(link:match("item:(%d+)")), q = GetBuybackItemInfo and select(4, GetBuybackItemInfo(i)) or 1 }
    end
end
-- Counts what has really left its slot; the merchant may have refused it.
local function checkLeaving()
    for i = #leaving, 1, -1 do
        local x = leaving[i]
        local there = readSlot(x.bag, x.slot)
        if not there or there.id ~= x.id or there.q ~= x.was then
            table.remove(leaving, i)
            Sales.OnVendored(x.id, x.q)
        end
    end
end
local function leave(bag, slot, q)
    local x = atMerchant and bags[bag] and bags[bag][slot]
    if not x or (vendorPays(x.id) or 0) <= 0 then return end
    for _, y in ipairs(leaving) do if y.bag == bag and y.slot == slot then return end end
    local sale = { bag = bag, slot = slot, id = x.id, q = q or x.q, was = x.q }
    leaving[#leaving + 1] = sale
    C_Timer.After(2, function()
        pcall(checkLeaving)
        for i, y in ipairs(leaving) do if y == sale then table.remove(leaving, i); break end end
    end)
end

function Sales.OnMerchantEvent(event)
    if event == "MERCHANT_SHOW" then atMerchant, held = true, nil
    elseif event == "MERCHANT_CLOSED" then atMerchant, held = false, nil end
    checkLeaving()
    if atMerchant then readMerchant() end
end

--- Right-clicking an item, dragging it (or part of a stack) onto the merchant, and buying back.
function Sales.HookMerchant()
    local C = C_Container
    local function hook(name, fn)
        local inTable = C and C[name]
        local run = function(...) report(pcall(fn, ...)) end
        if inTable then hooksecurefunc(C, name, run) elseif _G[name] then hooksecurefunc(name, run) end
    end
    hook("UseContainerItem", function(bag, slot) leave(bag, slot) end)
    local function lift(bag, slot, q)
        held = atMerchant and CursorHasItem and CursorHasItem() and { bag = bag, slot = slot, q = q } or nil
    end
    hook("PickupContainerItem", function(bag, slot) lift(bag, slot) end)
    hook("SplitContainerItem", lift)
    local function drop()
        if held then leave(held.bag, held.slot, held.q) end
        held = nil
    end
    for _, name in ipairs({ "PickupMerchantItem", "SellCursorItem" }) do if _G[name] then hooksecurefunc(name, function() report(pcall(drop)) end) end end
    if ClearCursor then hooksecurefunc("ClearCursor", function() held = nil end) end
    if BuybackItem then
        hooksecurefunc("BuybackItem", function(i)
            local x, n = buyback[i], #buyback
            if not (x and x.id) then return end
            C_Timer.After(1, function() -- full bags or no money: it stays in the list
                if GetNumBuybackItems() < n or not atMerchant then report(pcall(Sales.OnBuyback, x.id, x.q)) end
            end)
        end)
    end
end

local VENDORED = { "^i sold (.+) to a vendor$", "^sold (.+) to a vendor$", "^i sold (.+) to vendors?$", "^sold (.+) to vendors?$",
    "^i sold (.+) to the vendor$", "^sold (.+) to the vendor$", "^i vendored (.+)$", "^vendored (.+)$" }
--- "sold 75 linen bags to a vendor": for sales AskBot didn't see. Returns the item's name and how many
--- (nil: all but what this character still has in its bags and bank).
function Sales.vendoredQuestion(q)
    for _, p in ipairs(VENDORED) do
        local what = q:match(p)
        if what then
            local n, name = what:match("^(%d+)x? (.+)$")
            return ((name or what):gsub("^all ", ""):gsub("^my ", ""):gsub("^the ", "")), tonumber(n)
        end
    end
end
function Sales.answerVendored(name, n)
    if AskBot.asker then return say("That changes the owner's own records, so it needs your own AskBot.") end
    if not recording() then return say("Auction history is off (/ab options), so nothing is recorded.") end
    if not store().lots then seedLots() end
    local id, known
    for i = #store().log, 1, -1 do
        local e = store().log[i]
        local low = e.id and e.name and e.name:lower()
        if low and (low == name or low .. "s" == name) then id, known = e.id, e.name; break end
    end
    local had = id and unitsHeld(id) or 0
    if had == 0 then return say("I don't have you down for any " .. (known or name) .. " you crafted or bought.") end
    if not n then
        local count = (C_Item and C_Item.GetItemCount) or GetItemCount
        local here = count and count(id, true) or 0
        n = had - here
        if n <= 0 then return say("You still have " .. here .. " " .. known .. " here, and I had you down for " .. had .. ", so there's nothing to take off.") end
    end
    n = math.min(n, had)
    Sales.OnVendored(id, n)
    return say("Noted: " .. n .. " " .. known .. " sold to a vendor. That leaves " .. (had - n) .. ".")
end

function Sales.OnCraft(spell)
    if not recording() then return end
    local c = AskBot.Crafts.bySpell[spell]
    if not (c and c.item) then return end
    seedLots()
    local cost, missing, paidAny = 0, nil, nil
    for _, r in ipairs(c.reagents) do
        local paid, got = takeLots(r.id, r.count)
        if got > 0 then cost, paidAny = cost + paid, true end
        if got < r.count then
            local p = AskBot.Professions.reagentPrice(r.id, true)
            if p then cost = cost + p * (r.count - got) else missing = true end
        end
    end
    if not missing then addMade(c.item, c.made, cost / math.max(1, c.made)) end
    local s, t, who = store(), now(), charName()
    local last = s.log[#s.log]
    if last and last.k == "crafted" and last.id == c.item and last.c == who and t - last.t <= MERGE_SECONDS then
        last.q, last.cost, last.t = last.q + c.made, last.cost + cost, t
        if missing then last.missing = true end
        if paidAny then last.paid = true end
        return last
    end
    return add({ k = "crafted", id = c.item, name = productName(c), q = c.made, cost = cost,
        missing = missing, spell = spell, paid = paidAny })
end

-- The item in the AH's sell slot, read as it changes (the slot may be empty once PostAuction returns).
local slot
function Sales.OnSellSlot()
    if not GetAuctionSellItemInfo then return end
    local name, _, count, _, _, _, _, _, _, itemID = GetAuctionSellItemInfo()
    slot = name and { name = name, id = itemID, q = count } or nil
end

local HOURS = { [1] = 2, [2] = 8, [3] = 24, [120] = 2, [480] = 8, [1440] = 24 }

-- Auctionator says what it's about to post (its PostAttempt event, just before it calls PostAuction),
-- with the item's link: no postings were recorded on Forever from PostAuction alone (2026-12-07).
local fromAuctionator
function Sales.OnAuctionatorPost(d)
    if type(d) ~= "table" or not recording() then return end
    local link = d.itemInfo and d.itemInfo.itemLink
    local id = link and tonumber(link:match("item:(%d+)"))
    local name = link and link:match("%[(.-)%]")
    if not name then return end
    fromAuctionator = true
    local stacks = d.numStacks or 1
    return add({ k = "posted", id = id, name = name, q = d.stackSize or 1, stacks = stacks, bid = d.startingBid,
        buyout = d.buyoutPrice, hours = HOURS[d.duration] or d.duration,
        deposit = d.deposit, via = "Auctionator" }) -- Auctionator's deposit is for all the stacks
end

function Sales.OnPost(minBid, buyout, runTime, stackSize, numStacks)
    -- Auctionator's post: already recorded from its event.
    if fromAuctionator then fromAuctionator = false; return end
    if not recording() then return end
    local name, _, count, _, _, _, _, _, _, itemID
    if GetAuctionSellItemInfo then
        local ok, n, _, c, _, _, _, _, _, _, i = pcall(GetAuctionSellItemInfo)
        if ok then name, count, itemID = n, c, i end
    end
    if type(name) ~= "string" then name = nil end
    if not name and slot then name, itemID, count = slot.name, slot.id, slot.q end
    slot = nil -- posted: the next post reads the slot afresh
    if not name then return end
    if not itemID then itemID = idForName(name) end
    local hours = HOURS[runTime] or runTime
    local deposit
    -- Classic clients: GetAuctionDeposit(duration, bid, buyout, stack, stacks), as Auctionator uses it.
    local okD, dep
    if GetAuctionDeposit then okD, dep = pcall(GetAuctionDeposit, runTime, minBid, buyout, stackSize, numStacks)
    elseif CalculateAuctionDeposit then okD, dep = pcall(CalculateAuctionDeposit, runTime, stackSize, numStacks) end
    if okD and type(dep) == "number" then deposit = dep end
    return add({ k = "posted", id = itemID, name = name, q = stackSize or count or 1, stacks = numStacks or 1,
        bid = minBid, buyout = buyout, hours = hours, deposit = deposit })
end

-- Your auctions as the AH's Auctions tab lists them (AUCTION_OWNED_LIST_UPDATE): a snapshot per
-- character in AskBotDB.sales.listed[character] = { t, items = { { id, name, q, bid, buyout,
-- timeLeft (1 under 30 min, 2 under 2 h, 3 under 8 h, 4 longer), sold } } }. Auctions there that
-- no posting accounts for (posted before AskBot recorded postings, or a posting it missed) get a
-- posting, so their sales get a stack size.
local BACKFILL_SECONDS = 2 * 86400
-- Your auctions, from the modern AH (C_AuctionHouse: Forever) or the legacy one: { id, name, q, bid,
-- buyout (for the whole auction), each (the price the posting is matched on: per unit for
-- commodities, else the auction's buyout), timeLeft 1-4, sold }.
local function linkName(link)
    local n = link and link:match("%[(.-)%]")
    return n ~= "" and n or nil
end
local function ownedAuctions()
    local A = C_AuctionHouse
    if A and A.GetNumOwnedAuctions and A.GetOwnedAuctionInfo then
        local out = {}
        for i = 1, A.GetNumOwnedAuctions() or 0 do
            local info = A.GetOwnedAuctionInfo(i)
            if type(info) == "table" then
                local link = info.itemLink
                local id = info.itemKey and info.itemKey.itemID or (link and tonumber(link:match("item:(%d+)")))
                local name = linkName(link) or (id and productName({ item = id }))
                local q = info.quantity or 1
                -- Listed: priced per unit. Sold (gold in the mail): the whole auction's price (Forever,
                -- 2026-12-07: 16 Chunk of Boar Meat posted at 43c each read 688c).
                local sold = info.status == 1
                local amount, each, buyout = info.buyoutAmount, nil, nil
                if amount then
                    if sold then buyout, each = amount, math.floor(amount / q + 0.5)
                    else each, buyout = amount, amount * q end
                end
                if name then
                    out[#out + 1] = { id = id, name = name, q = q, bid = info.bidAmount, buyout = buyout, each = each,
                        timeLeft = type(info.timeLeft) == "number" and info.timeLeft + 1 or nil, sold = sold or nil }
                end
            end
        end
        return out
    end
    if not (GetNumAuctionItems and GetAuctionItemInfo) then return nil end
    local out = {}
    for i = 1, GetNumAuctionItems("owner") or 0 do
        local name, _, count, _, _, _, _, minBid, _, buyout, _, _, _, _, _, saleStatus, itemId = GetAuctionItemInfo("owner", i)
        if name then
            out[#out + 1] = { id = itemId, name = name, q = count or 1, bid = minBid, buyout = buyout,
                each = buyout and math.floor(buyout / (count or 1) + 0.5),
                timeLeft = GetAuctionItemTimeLeft and GetAuctionItemTimeLeft("owner", i), sold = saleStatus == 1 or nil }
        end
    end
    return out
end

function Sales.OnOwnedList(onlyIfAny)
    if not recording() then return end
    local items = ownedAuctions()
    if not items or (onlyIfAny and #items == 0) then return end
    local s, who, t = store(), charName(), now()
    s.listed = s.listed or {}
    s.listed[who] = { t = t, items = items }
    -- Units posted in the last two days by this character, per item and price per unit. Matched in
    -- units, not stacks: what's left of a partly sold stack (28 of 44) is still that posting.
    local function key(id, name, each) return tostring(id or name) .. "|" .. tostring(each) end
    local pool = {}
    for i = #s.log, 1, -1 do
        local e = s.log[i]
        if e.t < t - BACKFILL_SECONDS then break end
        if e.k == "posted" and e.c == who then
            local q = e.q or 1
            local each = e.buyout and math.floor(e.buyout / q + 0.5) or e.each
            local k = key(e.id, e.name, each)
            pool[k] = (pool[k] or 0) + q * (e.stacks or 1)
        end
    end
    -- Auctions with no posting left to cover them were posted before recording (or elsewhere).
    local missing, order = {}, {}
    for _, a in ipairs(items) do
        local k = key(a.id, a.name, a.each)
        if (pool[k] or 0) >= a.q then pool[k] = pool[k] - a.q
        else
            pool[k] = 0
            local mk = k .. "|" .. a.q
            if not missing[mk] then missing[mk] = { a = a, n = 0 }; order[#order + 1] = mk end
            missing[mk].n = missing[mk].n + 1
        end
    end
    local added = 0
    for _, mk in ipairs(order) do
        local a, n = missing[mk].a, missing[mk].n
        add({ k = "posted", id = a.id, name = a.name, q = a.q, stacks = n, bid = a.bid,
            buyout = a.each and a.each * a.q, each = a.each, via = "auctions list" })
        added = added + n
    end
    return #items, added
end

-- Posted on the modern AH (C_AuctionHouse.PostItem / PostCommodity, Blizzard's Sell tab or
-- Auctionator's): `item` is the bag location. Items: one auction per unit at `buyout`; commodities:
-- one auction of `quantity` at `unitPrice` each.
function Sales.OnModernPost(commodity, item, duration, quantity, a, b)
    if not recording() then return end
    local link = C_Item and C_Item.GetItemLink and C_Item.GetItemLink(item)
    local id = (C_Item and C_Item.GetItemID and C_Item.GetItemID(item)) or (link and tonumber(link:match("item:(%d+)")))
    local name = linkName(link) or (id and productName({ item = id }))
    if not name then return end
    quantity = quantity or 1
    local A, ok, deposit = C_AuctionHouse, false, nil
    if commodity and A.CalculateCommodityDeposit then ok, deposit = pcall(A.CalculateCommodityDeposit, id, duration, quantity)
    elseif A.CalculateItemDeposit then ok, deposit = pcall(A.CalculateItemDeposit, item, duration, quantity) end
    if not (ok and type(deposit) == "number") then deposit = nil end
    if commodity then
        return add({ k = "posted", id = id, name = name, q = quantity, stacks = 1, buyout = (a or 0) * quantity, each = a,
            hours = HOURS[duration] or duration, deposit = deposit })
    end
    return add({ k = "posted", id = id, name = name, q = 1, stacks = quantity, bid = a, buyout = b, each = b,
        hours = HOURS[duration] or duration, deposit = deposit })
end

-- Reads the list once it settles (it fills in over several updates).
local ownedTimer
function Sales.ReadOwnedSoon(delay)
    if not (C_Timer and C_Timer.NewTimer) then return end
    if ownedTimer then ownedTimer:Cancel() end
    ownedTimer = C_Timer.NewTimer(delay or 0.5, function()
        local ok, err = pcall(Sales.OnOwnedList)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end)
end

local hooked
function Sales.Hook()
    if hooked or not hooksecurefunc then return end
    hooked = true
    report(pcall(Sales.NameSales))
    report(pcall(Sales.HookMerchant))
    -- Pre-hooks would taint the mail UI; a post-hook still sees the mail (it goes once the server replies).
    if TakeInboxMoney then hooksecurefunc("TakeInboxMoney", function(i) pcall(Sales.OnTake, i, "money") end) end
    if TakeInboxItem then hooksecurefunc("TakeInboxItem", function(i) pcall(Sales.OnTake, i, "item") end) end
    if AutoLootMailItem then
        hooksecurefunc("AutoLootMailItem", function(i)
            pcall(Sales.OnTake, i, "money"); pcall(Sales.OnTake, i, "item")
        end)
    end
    if PostAuction then hooksecurefunc("PostAuction", function(...) report(pcall(Sales.OnPost, ...)) end) end
    -- The Auctions tab asks for your auctions: read them a moment later, in case the event doesn't come.
    if GetOwnerAuctionItems then hooksecurefunc("GetOwnerAuctionItems", function() Sales.ReadOwnedSoon(1.5) end) end
    -- The modern AH (Forever's): Blizzard's Sell tab and Auctionator both post through these.
    local A = C_AuctionHouse
    if A then
        if A.PostItem then hooksecurefunc(A, "PostItem", function(...) report(pcall(Sales.OnModernPost, false, ...)) end) end
        if A.PostCommodity then hooksecurefunc(A, "PostCommodity", function(...) report(pcall(Sales.OnModernPost, true, ...)) end) end
        if A.QueryOwnedAuctions then hooksecurefunc(A, "QueryOwnedAuctions", function() Sales.ReadOwnedSoon(1.5) end) end
    end
    local A = _G.Auctionator
    local event = A and A.EventBus and A.Selling and A.Selling.Events and A.Selling.Events.PostAttempt
    if event then
        pcall(A.EventBus.Register, A.EventBus, {
            ReceiveEvent = function(_, name, details)
                if name == event then report(pcall(Sales.OnAuctionatorPost, details)) end
            end,
        }, { event })
    end
end

--------------------------------------------------------------------------------------------
-- "/ab sales": the last 7 days across your characters, in a few lines.
--------------------------------------------------------------------------------------------

local PATTERNS = { "^sales$", "^my sales$", "^auction sales$", "^ah sales$", "^what did i sell$", "^sales history$" }
function Sales.question(q)
    for _, p in ipairs(PATTERNS) do if q:find(p) then return true end end
    return false
end

function Sales.Summary(days, at)
    local since = (at or now()) - days * 86400
    local items, total = {}, { sold = 0, unk = 0, net = 0, expired = 0, posted = 0, bought = 0, spent = 0, deposits = 0, vendored = 0, vendorNet = 0 }
    for _, e in ipairs(store().log) do
        if e.t >= since and e.k == "vendored" then
            total.vendored, total.vendorNet = total.vendored + e.q, total.vendorNet + e.net
        elseif e.t >= since then
            local key = e.name or ("item " .. tostring(e.id))
            local it = items[key] or { name = key, sold = 0, unk = 0, net = 0, expired = 0 }
            items[key] = it
            if e.k == "sold" then
                local q = e.qs and e.q -- entries before the count was tracked: unknown
                local income = (e.net or 0) - (e.deposit or 0) -- the mail returns the deposit, paid when listed
                it.sold, it.unk, it.net = it.sold + (q or 0), (it.unk or 0) + (q and 0 or 1), it.net + income
                total.sold, total.unk, total.net = total.sold + (q or 0), total.unk + (q and 0 or 1), total.net + income
            elseif e.k == "expired" then
                it.expired = it.expired + 1; total.expired = total.expired + 1
            elseif e.k == "posted" then
                total.posted = total.posted + (e.stacks or 1)
                total.deposits = total.deposits + (e.deposit or 0)
            elseif e.k == "bought" then
                total.bought, total.spent = total.bought + (e.q or 1), total.spent + (e.price or 0)
            end
        end
    end
    local list = {}
    for _, it in pairs(items) do if it.sold > 0 or it.unk > 0 or it.expired > 0 then list[#list + 1] = it end end
    table.sort(list, function(a, b) return a.net > b.net or (a.net == b.net and a.name < b.name) end)
    return total, list
end

-- "5 sold", or "5 + 2 stacks sold" when some sales' counts are unknown.
local function soldText(x)
    if x.unk == 0 then return x.sold .. " sold" end
    return (x.sold > 0 and (x.sold .. " + ") or "") .. x.unk .. (x.unk == 1 and " stack" or " stacks") .. " sold"
end

-- Your auction history is yours: never told to someone asking with "!ask" (IsPersonalQuestion
-- refuses these first; this is the second line of defence).
local NOT_YOURS = "That's the owner's own auction history, so it needs your own AskBot."

function Sales.answer()
    if AskBot.asker then return say(NOT_YOURS) end
    local fmt = AskBot.Prices.Format
    local total, list = Sales.Summary(7)
    if #store().log == 0 then
        return say("No auction history yet. AskBot records what you post, and sales and expiries as you take them from the mailbox.")
    end
    say(GOLD .. "Last 7 days|r (all characters): " .. soldText(total) .. " for " .. fmt(total.net) .. " after the cut, "
        .. total.expired .. " expired, " .. total.posted .. " posted" .. (total.bought > 0 and (", " .. fmt(total.spent) .. " spent on the AH") or "")
        .. (total.vendored > 0 and (", " .. total.vendored .. " of your crafts and buys to vendors for " .. fmt(math.floor(total.vendorNet + 0.5))) or "") .. ".")
    for i = 1, math.min(5, #list) do
        local it = list[i]
        say("  " .. it.name .. ": " .. soldText(it) .. " " .. fmt(it.net) .. (it.expired > 0 and (GREY .. ", " .. it.expired .. " expired|r") or ""))
    end
    say(GREY .. "Full history: the My sales page of the planner in AskBot's GitHub repository (github.com/pannellmatt/AskBot).|r")
end

-- What's worth selling (or making) today, from your own sales history and today's AH prices.
-- An item you've sold before whose price now is well above its usual one; a craft you've made
-- whose product sells for well over today's mats (Bronze Bar at 3s from 1s 68c of bars).
local HOT = 1.25        -- now vs usual: worth listing
local CRAFT_MARGIN = 0.25 -- profit after the cut vs mats cost: worth making
local TIP_LINES = 4

-- Items some recipe uses as a reagent (bars, bolts, leather): a craft that makes one is mats -> mats.
local reagentIds
local function isReagent(id)
    if not reagentIds then
        reagentIds = {}
        for _, c in ipairs(AskBot.Crafts.list or {}) do
            for _, r in ipairs(c.reagents) do reagentIds[r.id] = true end
        end
    end
    return reagentIds[id]
end

-- Crafts this character knows: recorded from its profession windows, or a spell it knows.
local function knownCrafts()
    local C, D, out = AskBot.Crafts, AskBot.Data, {}
    for prof, p in pairs(AskBotCharDB and AskBotCharDB.professions or {}) do
        -- A profession the character doesn't have was another player's window, recorded before
        -- AskBot told them apart (Protect "knew" Enchanted Thorium Bar).
        local has = prof ~= "" and (not AskBot.ProfessionSkill or AskBot.ProfessionSkill(prof) ~= false)
        for _, c in ipairs(has and C.byProf and C.byProf[prof] or {}) do
            local name = C.Name and C.Name(c)
            local known = (name and D and D.NameKey and p.recipes and p.recipes[D.NameKey(name)])
                or (IsPlayerSpell and IsPlayerSpell(c.spell))
            if known then out[#out + 1] = c end
        end
    end
    return out
end

function Sales.Tips()
    local P = AskBot.Prices
    if not (P and P.Available and P.Available() and P.Auction) then return {} end
    local s, who, known = store(), charName(), knownCrafts()
    -- Each character's known recipes, kept account-wide so the others can suggest its crafts
    -- (mail it the mats). Updated whenever that character logs in.
    s.recipes = s.recipes or {}
    local spells = {}
    for _, c in ipairs(known) do spells[#spells + 1] = c.spell end
    s.recipes[who] = spells
    local seen = {}
    -- Who can make each item: this character first, then the others.
    local makers = {}
    local function maker(id, c, by)
        if not (id and c) then return end
        local m = makers[id] or {}
        makers[id] = m
        for _, x in ipairs(m) do if x.by == by then return end end
        m[#m + 1] = { c = c, by = by }
    end
    for _, e in ipairs(s.log) do
        -- Sales from before AskBot knew the item's id (the mail names it) go by name: Frilled
        -- Lichen's sales had no id, so it was never suggested.
        local id = (e.k == "sold" or e.k == "crafted") and (e.id or idForName(e.name))
        if id then
            local x = seen[id] or { id = id, name = e.name, units = 0, gross = 0 }
            seen[id] = x
            if e.k == "sold" and e.qs and (e.q or 0) > 0 and e.price then x.units = x.units + e.q; x.gross = x.gross + e.price end
        end
    end
    local bySpell = AskBot.Crafts.bySpell or {}
    -- A craft is worth a tip when its product is a mat (bars, bolts, leather) or you've sold it before.
    local function worth(c) return c and c.item and (isReagent(c.item) or seen[c.item]) end
    for _, c in ipairs(known) do if worth(c) then maker(c.item, c, who) end end
    for e = 1, #s.log do
        local x = s.log[e]
        if x.k == "crafted" and x.spell and x.c == who then maker(x.id, bySpell[x.spell], who) end
    end
    local others = {}
    for name in pairs(s.recipes) do if name ~= who then others[#others + 1] = name end end
    table.sort(others)
    for _, name in ipairs(others) do
        for _, spell in ipairs(s.recipes[name]) do
            local c = bySpell[spell]
            if worth(c) then maker(c.item, c, name) end
        end
    end
    for _, x in ipairs(s.log) do
        if x.k == "crafted" and x.spell and x.c and x.c ~= who then maker(x.id, bySpell[x.spell], x.c) end
    end

    local reagentPrice = AskBot.Professions and AskBot.Professions.reagentPrice
    local count = (C_Item and C_Item.GetItemCount) or GetItemCount
    local tips = {}
    local function fresh(id)
        local now, age = P.Auction(id), P.AgeDays and P.AgeDays(id)
        if now and (not age or age <= 1) then return now end
    end
    for id, x in pairs(seen) do
        local now = fresh(id)
        if now then
            local mine = x.units > 0 and math.floor(x.gross / x.units + 0.5) or nil
            -- Usual: the higher of the AH's typical price and what yours have sold for (Light
            -- Feather "usually 1s 10c" when yours sold at 6s 83c each).
            local typical = P.Typical and P.Typical(id)
            local usual = (typical and mine) and math.max(typical, mine) or typical or mine
            local have = count and (count(id, true) or 0) or 0
            if usual and now >= usual * HOT and (not mine or now >= mine) then
                tips[#tips + 1] = { id = id, kind = "sell", now = now, usual = usual, have = have,
                    score = (now / usual) * (have > 0 and 2 or 1) }
            end
        end
    end
    -- A craft is judged on prices that will still be there once it's made and listed: the product at
    -- the lower of now and usual, the AH mats at the higher. A spike baited Sulfuric Acid (87s now,
    -- usually 6s 66c; sold at 25s) and Heavy Grinding Stone (11s 50c now, Heavy Stone's cheapest
    -- listing 1s 59c against a usual 3s 12c; made at a loss), 2026-12-10.
    for id, m in pairs(makers) do
        local now = reagentPrice and fresh(id)
        local typical = now and P.Typical and P.Typical(id)
        local sale = typical and math.min(now, typical) or now
        local c = m[1].c
        local cost = now and 0
        for _, r in ipairs(now and c.reagents or {}) do
            local p, where = reagentPrice(r.id)
            if not p then cost = nil; break end
            local usual = where == "AH" and P.Typical and P.Typical(r.id)
            if usual then p = math.max(p, usual) end
            cost = cost + p * r.count
        end
        if cost and cost > 0 then
            cost = cost / math.max(1, c.made or 1)
            local gain = sale * 0.95 - cost
            if gain >= cost * CRAFT_MARGIN then
                local by = m[1].by ~= who and m[1].by or nil
                tips[#tips + 1] = { id = id, kind = "make", now = sale, spiked = now > sale and now or nil, cost = cost, gain = gain, by = by,
                    score = (1 + gain / cost) * (by and 0.8 or 1) }
            end
        end
    end
    table.sort(tips, function(a, b) return a.score > b.score end)
    return tips
end

local function tipLine(t)
    local P, Q = AskBot.Prices, AskBot.Quests
    local fmt = P.Format
    local name = (Q and Q.itemLinkText and Q.itemLinkText(t.id)) or tostring(t.id)
    local notes = (P.ThinNote and P.ThinNote(t.id) or "") .. (P.UnstableNote and P.UnstableNote(t.id) or "")
    if t.kind == "make" then
        return "  Make " .. name .. (t.by and (" on " .. GOLD .. (t.by:match("^[^-]+") or t.by) .. "|r") or "") .. ": sells " .. fmt(t.now) .. (t.spiked and (GREY .. " (usually; " .. fmt(t.spiked) .. " now)|r") or "") .. ", mats " .. fmt(t.cost) .. " (" .. GOLD .. "+" .. fmt(t.gain) .. "|r each after the cut)" .. notes
    end
    return "  Sell " .. name .. ": " .. GOLD .. fmt(t.now) .. "|r now, usually " .. fmt(t.usual)
        .. " (+" .. math.floor((t.now / t.usual - 1) * 100 + 0.5) .. "%)" .. (t.have > 0 and (GREY .. ", you have " .. t.have .. "|r") or "") .. notes
end

--- Prints the tips. `quiet`: at login, nothing when there's nothing to say. `hint` ends the
--- last line. Returns true when something was printed.
function Sales.answerTips(quiet, hint)
    if AskBot.asker then return say(NOT_YOURS) end
    local tips = Sales.Tips()
    if #tips == 0 then
        if not quiet then say("Nothing you've sold before is priced well above usual today, and no craft you've made or mats craft you know has a wide margin. (Needs AH prices from today's scan.)") end
        return false
    end
    say(GOLD .. "Worth selling today|r (from your sales and recipes):")
    local n = math.min(TIP_LINES, #tips)
    for i = 1, n do say(tipLine(tips[i]) .. (i == n and hint or "")) end
    return true
end

--- At login, when "Sales tips at login" is on (off for new installs) and history is recorded.
--- The first time, the message ends with how to stop it.
function Sales.LoginTips()
    if not AskBot.Option("salesTips") or not recording() then return end
    local hint = not AskBotDB.salesTipsHinted and (GREY .. "  (/ab sales tips off to stop this)|r") or nil
    if Sales.answerTips(true, hint) and hint then AskBotDB.salesTipsHinted = true end
end

local TIP_PATTERNS = { "what should i sell", "what to sell", "worth selling", "sell today", "^sales tips$", "^tips$" }
function Sales.tipsQuestion(q)
    if q:find("^sales tips off$") or q:find("^tips off$") then return "off" end
    if q:find("^sales tips on$") or q:find("^tips on$") then return "on" end
    for _, p in ipairs(TIP_PATTERNS) do if q:find(p) then return "ask" end end
end
function Sales.answerTipsQuestion(what)
    if AskBot.asker then return say(NOT_YOURS) end
    if what == "off" then AskBot.SetOption("salesTips", false); return say("Sales tips at login: off. (/ab sales tips on to turn them back on.)") end
    if what == "on" then AskBot.SetOption("salesTips", true); return say("Sales tips at login: on.") end
    return Sales.answerTips(false)
end
