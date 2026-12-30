-- planner/build.lua: bakes planner/data.js for the local profession levelling planner (planner/index.html).
-- Reads only what is already on this machine:
--   ForeverRecipes (addon data): recipes, skill colours, trainers, recipe vendors, vendor reagent prices, names
--   AuctionDB (saved variables): full AH scans of your realm (lowest price, median, quantity listed per scan)
--   Auctionator (saved variables): what vendors pay for items (sell value of products)
--   AuctionFlip (addon data, optional): what disenchanting gives on Forever; gear.json: products' quality and item level
--   AskBot (saved variables): merchant prices AskBot recorded (fills gaps in ForeverRecipes' vendor prices)
-- Run:  luajit planner\build.lua ["<...>\_forever_"]   (or double-click planner\update.cmd)
-- The planner service (planner/service) also passes an output folder, and an account folder name if one is
-- set:  luajit build.lua "<...>\_forever_" "<output folder>" [account]
-- With an output folder, a saved file that exists but can't be read stops the build, so the service keeps
-- the data it has; without one it is skipped, as before.
local here = (arg[0]:match("^(.*)[/\\]") or ".")
local outDir = arg[2] and arg[2]:gsub("\\", "/"):gsub("/$", "") or here
local strict, onlyAccount = arg[2] ~= nil, arg[3]
local root = (arg[1] or "C:/Program Files (x86)/World of Warcraft/_forever_"):gsub("\\", "/"):gsub("/$", "")
local FR = root .. "/Interface/AddOns/ForeverRecipes"

local function exists(p) local f = io.open(p, "rb"); if f then f:close() end; return f ~= nil end
assert(exists(FR .. "/Data/Recipes.lua"), "The addon ForeverRecipes isn't installed in " .. root .. "/Interface/AddOns")

-- The account folder whose saved variables hold AuctionDB's scans (the most recent one if several).
local sv
do
    local accounts = root .. "/WTF/Account"
    local windows = package.config:sub(1, 1) == "\\"
    local p = io.popen(windows and 'dir /b /ad "' .. accounts:gsub("/", "\\") .. '" 2>nul'
        or "ls -1 '" .. accounts:gsub("'", "'\\''") .. "' 2>/dev/null")
    local best = 0
    for acct in p:lines() do
        local d = root .. "/WTF/Account/" .. acct .. "/SavedVariables"
        local f = io.open(d .. "/AuctionDB.lua", "rb")
        if f then
            local size = f:seek("end"); f:close()
            if (not onlyAccount or acct:lower() == onlyAccount:lower()) and size > best then best, sv = size, d end
        end
    end
    p:close()
end
assert(sv, "No AuctionDB saved variables found: install AuctionDB and do a full AH scan, then /reload")

local function loadSV(name)
    -- Only data: on a home server these files come over the network, so they get no functions to call and no bytecode.
    local f, err = loadfile(sv .. "/" .. name, "t")
    local ok, vars = false, {}
    if f then ok, err = pcall(setfenv(f, vars)) end
    for k, v in pairs(vars) do if rawget(_G, k) == nil then _G[k] = v end end
    if strict and not ok and exists(sv .. "/" .. name) then error("Can't read " .. name .. ": " .. tostring(err), 0) end
end
loadSV("AuctionDB.lua"); loadSV("Auctionator.lua"); loadSV("AskBot.lua")

local ns = {}
for _, f in ipairs({ "Data/Recipes.lua", "Data/Sources.lua", "Data/Npcs.lua" }) do
    assert(loadfile(FR .. "/" .. f))("ForeverRecipes", ns)
end
-- Item info AskBot records in game: products' vendor sell price, recipe items' required level.
-- (Don't guess a recipe's level from its tooltip: the "Requires Level" shown there is often the
-- product's, e.g. Recipe: Fire Protection Potion shows the potion's level 23 but anyone can learn it.)
local itemInfo = AskBotDB and AskBotDB.itemInfo or {}
local function recipeLevel(id)
    local i = itemInfo[id]
    return i and i[1] or 0, i == nil
end
local frVersion = "?"
for line in io.lines(FR .. "/ForeverRecipes.toc") do frVersion = line:match("^## Version:%s*(%S+)") or frVersion end

local LINES = { [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [185] = "Cooking",
    [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting", [129] = "First Aid",
    [40] = "Poisons" }

local function npcFaction(npc)
    local n = ns.Npcs[npc]
    return n and n[2] or false -- "A", "H" or false (both)
end
-- Zones only some players can reach (paid areas): their trainers and vendors are left out.
local PAID_MAPS = { [2521] = "Zephras Isle" }
local function paidOnly(npc)
    local n = ns.Npcs[npc]
    for i = 3, n and #n or 0 do
        if type(n[i]) == "table" and n[i][2] and not PAID_MAPS[n[i][2]] then return false end
    end
    return n and type(n[3]) == "table" and PAID_MAPS[n[3][2]] and true or false
end
local function allowed(fac, side) return not fac or fac == side end

-- ---------------------------------------------------------------- recipes
local recipes, used = {}, {}
local function use(id) if id then used[id] = true end end
for spell, r in pairs(ns.Recipes) do
    local prof = LINES[r[1]]
    local meta = ns.RecipeMeta[spell] or {}
    if prof and meta.thresholdsKnown ~= false then
        local th, product = r[2], r[4]
        -- Trainer cost per faction (cheapest trainer of that side).
        local train = {}
        for _, t in ipairs(ns.Trainers[spell] or {}) do
            local fac = npcFaction(t[1])
            if paidOnly(t[1]) then fac = "none" end
            for _, side in ipairs({ "A", "H" }) do
                if allowed(fac, side) and (not train[side] or (t[2] or 0) < train[side]) then train[side] = t[2] or 0 end
            end
        end
        -- Trainers listed without a price and a recipe item to buy: the item is how it's learned
        -- (Goblin Rocket Fuel: Goblin Engineering trainers are listed, Alchemists buy the recipe).
        local priced = false
        for _, t in ipairs(ns.Trainers[spell] or {}) do if t[2] then priced = true end end
        if not priced and r[5] then train.A, train.H = nil, nil end
        if ns.AutomaticRecipes[spell] then train.A, train.H = 0, 0 end
        local reag = {}
        for i = 1, #(r[3] or {}), 2 do reag[#reag + 1] = r[3][i]; reag[#reag + 1] = r[3][i + 1]; use(r[3][i]) end
        local ri = r[5] or false
        use(ri); use(product and product[1])
        recipes[#recipes + 1] = { id = spell, prof = prof, th = th, item = product and product[1] or false,
            made = product and product[2] or 1, ri = ri, train = train, spec = meta.requiredSpecialization or false,
            lvl = meta.levelRequired or meta.minCharacterLevel or false, name = ns.RecipeNames[spell] or ("Spell " .. spell),
            reag = reag }
    end
end
table.sort(recipes, function(a, b) return a.id < b.id end)

-- Recipe items: vendor price per side, limited stock, whether anything else drops/gives it.
local recipeItems = {}
for _, rec in ipairs(recipes) do
    local ri = rec.ri
    if ri and not recipeItems[ri] then
        local e = { limited = false, other = (ns.Drops[ri] or ns.OtherDrops[ri] or ns.QuestRewards[ri]) and true or false }
        for npc, costs in pairs(ns.RecipeVendorCosts[ri] or {}) do
            local money, onlyMoney = 0, true
            for _, c in ipairs(costs) do if c.kind == "money" then money = money + c.amount else onlyMoney = false end end
            local fac = npcFaction(npc)
            if onlyMoney and money > 0 and not paidOnly(npc) then
                for _, side in ipairs({ "A", "H" }) do
                    if allowed(fac, side) and (not e[side] or money < e[side]) then
                        local n = ns.Npcs[npc]
                        local where = n and type(n[3]) == "table" and n[3][1]
                        e[side] = money
                        e["at" .. side] = n and (n[1] .. (where and (" in " .. where) or "")) or false
                    end
                end
            end
        end
        for _, sm in pairs(ns.SourceMeta[ri] and ns.SourceMeta[ri].limitedStockVendors or {}) do e.limited = true end
        if ns.SourceMeta[ri] and ns.SourceMeta[ri].limitedStockVendors then e.limited = true end
        e.level, e.est = recipeLevel(ri)
        recipeItems[ri] = e
    end
end

-- ---------------------------------------------------------------- vendor reagent prices (unlimited stock)
-- Per side: base unit price before discounts, and whether a reputation discount can apply.
local vendor = {}
local merchant = AskBotDB and AskBotDB.vendorPrices or {}
for id in pairs(used) do
    local sellers = ns.VendorSellers[id]
    if sellers and #sellers > 0 then
        local e = {}
        for _, s in ipairs(sellers) do
            local fac = s.faction or npcFaction(s.npc)
            if s.factionGroup == 2 then fac = "A" elseif s.factionGroup == 4 then fac = "H" end
            if s.npc and paidOnly(s.npc) then fac = "none" end
            local unit = s.price and s.price / math.max(1, s.stack or 1)
            for _, side in ipairs({ "A", "H" }) do
                if allowed(fac, side) then
                    local p = unit or merchant[id]
                    if p and (not e[side] or p < e[side][1]) then e[side] = { p, s.repFactionID and s.repFactionID > 0 and 1 or 0 } end
                end
            end
        end
        if e.A or e.H then vendor[id] = e end
    end
end

-- ---------------------------------------------------------------- disenchanting
-- AuctionFlip (MIT, by Joe Brenan) ships results recorded on Forever, by quality, armour or weapon, and item level band:
-- "2:a:15" = green armour up to item level 15. Read here, never shipped. Without it there is no Disenchant mode.
local AF = root .. "/Interface/AddOns/AuctionFlip"
local deItems, deKinds
do
    local af = {}
    local function data(file)
        local f = loadfile(AF .. "/Data/" .. file .. ".lua", "t")
        return f and pcall(setfenv(f, { ipairs = ipairs, pairs = pairs }), "AuctionFlip", af)
    end
    local gear = io.open(here .. "/gear.json", "rb")
    if gear and data("DisenchantBands") and data("NoDisenchant") and type(af.DE_VERIFIED) == "table" and type(af.NoDisenchant) == "table" then
        deItems, deKinds = {}, {}
        local bands, made = { 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 99 }, {}
        for _, r in ipairs(recipes) do if r.item then made[r.item] = true end end
        for line in gear:lines() do -- One item a line.
            local id = tonumber(line:match('^{"id":(%d+),'))
            local quality, level = tonumber(line:match('"q":(%d+)')), tonumber(line:match('"il":(%d+)'))
            if id and made[id] and quality and level and quality >= 2 and level >= (quality == 4 and 40 or 5) and not af.NoDisenchant[id] then
                for _, top in ipairs(bands) do
                    if level <= top then
                        local kind = quality .. (line:find('"d":', 1, true) and ":w:" or ":a:") .. top -- Only weapons have damage.
                        local seen = af.DE_VERIFIED[kind]
                        if seen and seen.n >= 20 then
                            deItems[id] = kind
                            if not deKinds[kind] then
                                local mats = {}
                                for mat, n in pairs(seen.mats) do mats[#mats + 1] = { mat, n / seen.n }; used[mat] = true end
                                table.sort(mats, function(a, b) return a[2] > b[2] end)
                                deKinds[kind] = { seen.n, mats }
                            end
                        end
                        break
                    end
                end
            end
        end
    end
    if gear then gear:close() end
end

-- ---------------------------------------------------------------- AH scans
local houses = {}
for key, h in pairs(AuctionDBForeverSaved and AuctionDBForeverSaved.houses or {}) do
    local side = key:match("Horde$") and "H" or "A"
    local scans = {}
    for _, s in ipairs(h.scans or {}) do scans[#scans + 1] = s[1] end
    local items = {}
    for id, hist in pairs(h.items or {}) do
        local n = tonumber(id)
        if n and used[n] then
            local pts = {}
            for ts, minU, med, qty in hist:gmatch("(%d+),(%d+),(%d+),(%d+)") do
                pts[#pts + 1] = string.format("[%s,%s,%s,%s]", ts, minU, med, qty)
            end
            items[#items + 1] = string.format("%d:[%s]", n, table.concat(pts, ","))
        end
    end
    houses[#houses + 1] = string.format('%q:{side:%q,scans:[%s],items:{%s}}', key, side, table.concat(scans, ","),
        table.concat(items, ","))
end
assert(#houses > 0, "AuctionDB has no scans yet: open the AH with AuctionDB and run a full scan, then /reload")

-- ---------------------------------------------------------------- write data.js
local function js(v)
    local t = type(v)
    if t == "string" then return (string.format("%q", v):gsub("\\\n", "\\n")) end
    if t == "number" then return (v == math.floor(v)) and string.format("%d", v) or tostring(v) end
    if t == "boolean" then return tostring(v) end
    if v == nil then return "null" end
    if #v > 0 or next(v) == nil then
        local o = {}
        for i = 1, #v do o[i] = js(v[i]) end
        return "[" .. table.concat(o, ",") .. "]"
    end
    local o = {}
    for k, x in pairs(v) do o[#o + 1] = (type(k) == "number" and k or string.format("%q", k)) .. ":" .. js(x) end
    return "{" .. table.concat(o, ",") .. "}"
end

-- Items in your auction history too: My sales estimates a lost deposit from the vendor price.
for _, e in ipairs(AskBotDB and AskBotDB.sales and AskBotDB.sales.log or {}) do
    if type(e.id) == "number" then used[e.id] = true end
end
local names, sell = {}, {}
for id in pairs(used) do
    if ns.ItemNames[id] then names[#names + 1] = id .. ":" .. js(ns.ItemNames[id]) end
    -- A recorded 0 doesn't beat Auctionator's price: some Forever gear has sell price 0 in the game's own table.
    local own = itemInfo[id] and itemInfo[id][2]
    local other = AUCTIONATOR_VENDOR_PRICE_CACHE and tonumber(AUCTIONATOR_VENDOR_PRICE_CACHE[tostring(id)])
    local s = own and own > 0 and own or other or own
    if s then sell[#sell + 1] = id .. ":" .. s end
end

local rl = {}
for _, r in ipairs(recipes) do
    -- [spell, prof, orange, yellow, green, grey, item, made, recipeItem, trainA, trainH, spec, charLevel, name, reagents]
    rl[#rl + 1] = js({ r.id, r.prof, r.th[1], r.th[2], r.th[3], r.th[4], r.item, r.made, r.ri,
        r.train.A or false, r.train.H or false, r.spec, r.lvl, r.name, r.reag })
end
local ril = {}
for id, e in pairs(recipeItems) do ril[#ril + 1] = id .. ":" .. js({ e.A or false, e.H or false, e.limited, e.other, e.atA or false, e.atH or false, e.level, e.est }) end
local vl = {}
for id, e in pairs(vendor) do vl[#vl + 1] = id .. ":" .. js({ e.A or false, e.H or false }) end

local out = assert(io.open(outDir .. "/data.js", "wb"))
out:write("// Generated by planner/build.lua on ", os.date("%Y-%m-%d %H:%M"), "; do not edit. Re-run update.cmd after an AH scan.\n",
    "window.PLANNER_DATA={built:", os.time(), ",frVersion:", js(frVersion), ",\n",
    "houses:{", table.concat(houses, ",\n"), "},\n",
    "recipes:[", table.concat(rl, ",\n"), "],\n",
    "recipeItems:{", table.concat(ril, ","), "},\n",
    "vendor:{", table.concat(vl, ","), "},\n",
    "sell:{", table.concat(sell, ","), "},\n",
    -- Disenchanting: each product's kind, and what a kind gives: [times seen, [[mat, average a disenchant], ...]].
    deItems and "de:{items:" .. js(deItems) .. ",kinds:" .. js(deKinds) .. "},\n" or "",
    "names:{", table.concat(names, ",\n"), "}};\n")
out:close()
local nInfo = 0
for _ in pairs(itemInfo) do nInfo = nInfo + 1 end
print(nInfo == 0 and "No item info from AskBot yet: log in with AskBot (it records it 20 s after login), /reload, then run this again for vendor sell prices and recipe levels."
    or (nInfo .. " items' required level and sell price recorded by AskBot."))
print(string.format("planner/data.js: %d recipes, %d AH houses, %d vendor reagents, %d item names (ForeverRecipes %s, saved variables in %s)",
    #recipes, #houses, #vl, #names, frVersion, sv))

-- ---------------------------------------------------------------- your own auction history (sales.html)
-- AskBot's account-wide log (Sales.lua): postings, sales, expiries, cancellations and AH purchases.
do
    local log = AskBotDB and AskBotDB.sales and AskBotDB.sales.log or {}
    local rows = {}
    for _, e in ipairs(log) do
        -- [time, kind, character, item id, name, count, price (crafted: reagent cost), deposit, cut, net, hours, stacks, partial cost]
        -- count 0 = unknown: a sale recorded before AskBot tracked where the count came from (qs)
        local q = (e.k == "sold" and not e.qs) and 0 or e.q or (e.k == "sold" and 0 or 1)
        rows[#rows + 1] = js({ e.t or 0, e.k or "?", e.c or "?", e.id or 0, e.name or "", q, e.price or e.buyout or e.cost or 0,
            e.deposit or 0, e.cut or 0, e.net or 0, e.hours or 0, e.stacks or 1, e.missing and 1 or 0 })
    end
    -- What each character had listed when it last opened the Auctions tab:
    -- { character, time, { { id, name, count, bid, buyout, timeLeft, sold } } }
    local listed = {}
    for who, snap in pairs(AskBotDB and AskBotDB.sales and AskBotDB.sales.listed or {}) do
        local items = {}
        for _, a in ipairs(snap.items or {}) do
            items[#items + 1] = js({ a.id or 0, a.name or "", a.q or 1, a.bid or 0, a.buyout or 0, a.timeLeft or 0, a.sold and 1 or 0 })
        end
        listed[#listed + 1] = "[" .. js(who) .. "," .. (snap.t or 0) .. ",[" .. table.concat(items, ",") .. "]]"
    end
    local f = assert(io.open(outDir .. "/sales.js", "wb"))
    f:write("// Generated by planner/build.lua on ", os.date("%Y-%m-%d %H:%M"), " from AskBot's saved auction history; do not edit.\n",
        "window.SALES_DATA={built:", os.time(), ",rows:[", table.concat(rows, ",\n"), "],\nlisted:[", table.concat(listed, ",\n"), "]};\n")
    f:close()
    print(#rows == 0 and "planner/sales.js: no auction history yet (AskBot records it as you post and take AH mail)."
        or string.format("planner/sales.js: %d auction history entries.", #rows))
end

-- ---------------------------------------------------------------- every item's prices (the service's Grind and Farm pages)
-- Only with an output folder. Per house: AuctionDB's history of every item as it stores it ("time,min,median,quantity"
-- apart by spaces; random-suffix gear is "item:suffix"), and what vendors pay, by source.
if outDir ~= here then
    local hs = {}
    for key, h in pairs(AuctionDBForeverSaved.houses) do
        local items, daily, last = {}, {}, 0
        -- Days before the recent scans: time, lowest, median, listed, and how many scans (left out).
        for id, hist in pairs(h.daily or {}) do
            id = tostring(id)
            if id:match("^%d+$") or id:match("^%d+:%-?%d+$") then
                daily[#daily + 1] = '"' .. id .. '":"' .. hist:gsub("(%d+,%d+,%d+,%d+),%d+", "%1"):gsub("[^%d, ]", " ") .. '"'
            end
        end
        for _, s in ipairs(h.scans or {}) do last = math.max(last, s[1]) end
        for id, hist in pairs(h.items or {}) do
            id = tostring(id)
            if id:match("^%d+$") or id:match("^%d+:%-?%d+$") then items[#items + 1] = '"' .. id .. '":"' .. hist:gsub("[^%d, ]", " ") .. '"' end
        end
        hs[#hs + 1] = js(key) .. ':{"scan":' .. last .. ',"items":{' .. table.concat(items, ",\n") .. '},"daily":{' .. table.concat(daily, ",\n") .. "}}"
    end
    local own, other = {}, {}
    for id, i in pairs(itemInfo) do if type(id) == "number" and i[2] then own[#own + 1] = '"' .. id .. '":' .. js(i[2]) end end
    for id, v in pairs(AUCTIONATOR_VENDOR_PRICE_CACHE or {}) do
        if tonumber(id) and tonumber(v) then other[#other + 1] = '"' .. tonumber(id) .. '":' .. js(tonumber(v)) end
    end
    -- Your own kills and loot (AskBot's Farming.lua), as rows of numbers.
    local farm = AskBotDB and type(AskBotDB.farm) == "table" and AskBotDB.farm or {}
    local function list(rows) return "[" .. table.concat(rows, ",") .. "]" end
    local clean = (farm.v or 1) >= 3 -- before, XP had the rested bonus in it
    local chars = {}
    for name, c in pairs(farm.chars or {}) do
        local kills = {}
        for npc, levels in pairs(c.kills or {}) do
            for level, e in pairs(levels) do
                kills[#kills + 1] = list({ npc, level, e.n, e.f, e.p, e.s, clean and e.x or 0, clean and e.xs or 0, 0 })
                local b = e.b -- with extra buffs on
                if b then kills[#kills + 1] = list({ npc, level, b.n, b.f, b.p, b.s, b.x, b.xs, 1 }) end
            end
        end
        chars[#chars + 1] = '{"name":' .. js(name) .. ',"class":' .. js(c.class) .. ',"level":' .. (c.level or 0) .. ',"last":' .. (c.t or 0)
            .. ',"kills":' .. list(kills) .. "}"
    end
    -- Each stretch of farming, the open one too once it's long enough to be kept.
    local sessions, names = {}, {}
    local function pairsRow(t) local row = {} for id, n in pairs(t or {}) do row[#row + 1] = id; row[#row + 1] = n end return list(row) end
    local function num(v) return string.format("%.10g", tonumber(v) or 0) end
    local function session(s)
        sessions[#sessions + 1] = '{"who":' .. js(s.who) .. ',"level":' .. num(s.level) .. ',"map":' .. num(s.map) .. ',"x":' .. num(s.x) .. ',"y":' .. num(s.y)
            .. ',"start":' .. num(s.t) .. ',"end":' .. num(s.e) .. ',"kills":' .. num(s.n) .. ',"seconds":' .. num(s.s) .. ',"coin":' .. num(s.c)
            .. ',"xp":' .. num(s.xp) .. ',"rested":' .. num(s.r) .. ',"buffed":' .. num(s.b) .. ',"mobs":' .. pairsRow(s.mobs) .. ',"items":' .. pairsRow(s.items) .. "}"
    end
    for _, s in ipairs(farm.sessions or {}) do session(s) end
    if farm.now and (farm.now.n or 0) >= 10 then session(farm.now) end
    for id, name in pairs(farm.names or {}) do names[#names + 1] = '"' .. id .. '":' .. js(name) end
    local function lootRows(t)
        local rows = {}
        for npc, l in pairs(t or {}) do
            local row = { npc, l.n, l.c }
            for id, i in pairs(l.i) do row[#row + 1] = id; row[#row + 1] = i[1]; row[#row + 1] = i[2] end
            rows[#rows + 1] = list(row)
        end
        return list(rows)
    end
    -- What each character wears (AskBot's Worn.lua), for the Upgrade Finder.
    local worn = {}
    for name, w in pairs(AskBotDB and type(AskBotDB.worn) == "table" and AskBotDB.worn or {}) do
        local items, plain, skills, quests = {}, {}, {}, {}
        for slot, key in pairs(w.items or {}) do items[#items + 1] = '"' .. slot .. '":' .. js(tostring(key)) end
        for slot, p in pairs(w.plain or {}) do
            plain[#plain + 1] = '"' .. slot .. '":{"name":' .. js(p[1]) .. ',"twoHand":' .. tostring(p[2] and true or false)
                .. ',"armor":' .. (tonumber(p[3]) or 0) .. ',"dps":' .. (tonumber(p[4]) or 0) .. "}"
        end
        for i, s in ipairs(w.skills or {}) do skills[i] = js(s) end
        local ranks = {}
        for name, rank in pairs(w.ranks or {}) do ranks[#ranks + 1] = js(name) .. ":" .. (tonumber(rank) or 0) end
        for i, q in ipairs(w.quests or {}) do quests[i] = tostring(tonumber(q) or 0) end
        worn[#worn + 1] = '{"name":' .. js(name) .. ',"class":' .. js(w.class) .. ',"side":' .. js(w.side or "") .. ',"spec":' .. js(w.spec or "")
            .. ',"level":' .. (w.level or 0) .. ',"at":' .. (w.t or 0) .. ',"items":{' .. table.concat(items, ",") .. '},"plain":{' .. table.concat(plain, ",")
            .. '},"ranks":{' .. table.concat(ranks, ",") .. '},"skills":' .. list(skills) .. ',"quests":' .. list(quests) .. "}"
    end
    local f = assert(io.open(outDir .. "/prices.json", "wb"))
    f:write('{"played":{"chars":', list(chars), ',"loot":', lootRows(farm.loot), ',"skin":', lootRows(farm.skin), ',"sessions":', list(sessions), ',"names":{', table.concat(names, ","), "}},\n")
    f:write('"worn":', list(worn), ",\n")
    -- What's left of what you bought or crafted, and what it cost: AskBot takes off what you sell or craft with.
    local lots = {}
    for id, l in pairs(AskBotDB and AskBotDB.sales and AskBotDB.sales.lots or {}) do
        local n, cost = 0, 0
        for _, x in pairs(l) do n, cost = n + (x.q or 0), cost + (x.q or 0) * (x.each or 0) end
        if type(id) == "number" and n > 0 then lots[#lots + 1] = string.format('"%d":[%d,%.0f]', id, n, cost) end
    end
    -- Every recipe's profession, what it makes, what teaches it and its mats; and mats a vendor sells without limit.
    local all, sellers, crafters = {}, {}, {}
    for _, r in ipairs(recipes) do
        local mats = {}
        for i = 1, #r.reag, 2 do mats[#mats + 1] = num(r.reag[i]) end
        all[#all + 1] = '{"prof":' .. js(r.prof) .. ',"item":' .. num(r.item or 0) .. ',"teacher":' .. num(r.ri or 0) .. ',"mats":' .. list(mats) .. "}"
    end
    for id, e in pairs(vendor) do
        local p = e.A or e.H
        if p then sellers[#sellers + 1] = '"' .. id .. '":' .. js(p[1]) end
    end
    -- The recipes AskBot saw in each character's profession windows: in the characters' own saved files.
    -- (Windows can't open a name outside its own alphabet from here: such a character is left out there.)
    do
        local account = sv:match("^(.*)/SavedVariables$")
        local windows = package.config:sub(1, 1) == "\\"
        local p = io.popen(windows and 'dir /b /s /a-d "' .. account:gsub("/", "\\") .. '\\AskBot.lua" 2>nul'
            or "find '" .. account:gsub("'", "'\\''") .. "' -mindepth 4 -maxdepth 4 -name AskBot.lua 2>/dev/null")
        local PRIMARY = { Alchemy = true, Blacksmithing = true, Enchanting = true, Engineering = true, Herbalism = true,
            Leatherworking = true, Mining = true, Skinning = true, Tailoring = true }
        for path in p:lines() do
            local who = path:gsub("\\", "/"):match("/([^/]+)/SavedVariables/AskBot%.lua$")
            local chunk = who and loadfile(path, "t")
            local vars = {}
            if chunk and pcall(setfenv(chunk, vars)) and type(vars.AskBotCharDB) == "table" and type(vars.AskBotCharDB.professions) == "table" then
                -- A character has two main professions at most: the two seen last. Older ones were dropped, or were
                -- another player's linked window (AskBot clears those out at that character's next login).
                local main, seen = {}, {}
                for prof, x in pairs(vars.AskBotCharDB.professions) do
                    if PRIMARY[prof] and type(x) == "table" then main[#main + 1] = prof; seen[prof] = tonumber(x.seen) or 0 end
                end
                table.sort(main, function(a, b) return seen[a] > seen[b] end)
                for i = 3, #main do vars.AskBotCharDB.professions[main[i]] = nil end
                for prof, x in pairs(vars.AskBotCharDB.professions) do
                    local known = {}
                    for _, r in pairs(type(x) == "table" and type(x.recipes) == "table" and x.recipes or {}) do
                        if type(r) == "table" and tonumber(r.item) then
                            local mats = {}
                            for _, g in ipairs(r.reagents or {}) do mats[#mats + 1] = num(g.id); mats[#mats + 1] = num(g.count) end
                            known[#known + 1] = '{"item":' .. num(r.item) .. ',"made":' .. num(r.made or 1) .. ',"name":' .. js(tostring(r.name)) .. ',"mats":' .. list(mats) .. "}"
                        end
                    end
                    if prof ~= "" and #known > 0 then
                        crafters[#crafters + 1] = '{"name":' .. js((who:gsub("%-", " "))) .. ',"prof":' .. js(tostring(prof)) .. ',"rank":' .. num(x.rank) .. ',"recipes":' .. list(known) .. "}"
                    end
                end
            end
        end
        p:close()
    end
    f:write('"crafters":', list(crafters), ',\n"recipes":', list(all), ',\n"sellers":{', table.concat(sellers, ","), "},\n")
    f:write('"lots":{', table.concat(lots, ","), "},\n")
    f:write('"houses":{', table.concat(hs, ",\n"), '},\n"askbot":{', table.concat(own, ","), '},\n"auctionator":{', table.concat(other, ","), "}}\n")
    f:close()
end
