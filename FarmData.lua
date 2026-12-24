-- FarmData.lua
-- Works out farms in game from the forever-db addon (by Fatedfr: folder ForeverDB, loaded only when asked for) and AHDB's
-- price history, for players without the planner service. The same rules as planner/build_world.lua and
-- planner/service/AskBot.Planner.Core (World.cs, Market.cs, FarmRanker.cs, Guesses.cs), whose comments say why; keep them
-- in step. Only forever-db's smaller part is read: ForeverDB_Full has more of the rare drops, but takes three times the memory.
-- Nothing of forever-db is saved or shipped (GPL-3.0 / CC BY-SA 4.0).

local _, AskBot = ...
local FarmData = {}
AskBot.FarmData = FarmData

local floor, max, min, sqrt, huge = math.floor, math.max, math.min, math.sqrt, math.huge
local DAY = 86400
local SOLD_SHARE, MARKET_SHARE, SLIDE, CUT = 0.6, 0.3, 0.3, 0.05
local KILL_SECONDS, OTHER_SECONDS, RUN, RESPAWN, HOURS = 20, 4, 7, 300, 2
local LINK, MIN_SPAWNS, SKINNED_CORPSES = 60, 3, 10
local CHANCE_WEIGHT, COIN_WEIGHT, MIN_CORPSES = 100, 10, 30
local MAX_UNCOUNTED, WORLD_SOURCES, WORLD_SPREAD, WORLD_CORPSES = 0.05, 50, 10, 300
local SKIP_ZONES = { [2521] = true, [2665] = true } -- a paid area
local NEEDED = { "npc", "nfac", "nsvc", "drop", "seen", "skin", "gold", "kxp", "resp", "spw", "spm", "umaa", "item", "iprice", "ctype" }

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

--------------------------------------------------------------------------------------------
-- Farms
--------------------------------------------------------------------------------------------

--- Spawns within LINK yards of each other are one spot: { count, spacing, zone, x, y } (x, y in percent of the zone's map).
local function clusters(spawns, zoneOf)
    local cells = {}
    local function key(x, y, c) return c * 1e8 + (floor(x / LINK) + 2000) * 1e4 + floor(y / LINK) + 2000 end
    for i, s in ipairs(spawns) do
        local k = key(s.x, s.y, s.c)
        cells[k] = cells[k] or {}
        table.insert(cells[k], i)
    end
    local seen, nearest, out = {}, {}, {}
    for i = 1, #spawns do
        if not seen[i] then
            seen[i] = true
            local group, at = { i }, 1
            while group[at] do
                local a = group[at]
                local s = spawns[a]
                for dx = -1, 1 do
                    for dy = -1, 1 do
                        for _, b in ipairs(cells[key(s.x + dx * LINK, s.y + dy * LINK, s.c)] or {}) do
                            if b ~= a then
                                local d = sqrt((s.x - spawns[b].x) ^ 2 + (s.y - spawns[b].y) ^ 2)
                                if d <= LINK then
                                    nearest[a] = min(nearest[a] or huge, d)
                                    if not seen[b] then seen[b] = true; group[#group + 1] = b end
                                end
                            end
                        end
                    end
                end
                at = at + 1
            end
            local count, gaps, mx, my = 0, 0, 0, 0
            for _, g in ipairs(group) do
                local s = spawns[g]
                count, gaps, mx, my = count + s.share, gaps + (nearest[g] or 0), mx + s.x, my + s.y
            end
            if count >= MIN_SPAWNS then
                local zones, zone = {}, nil
                for _, g in ipairs(group) do
                    local z = zoneOf(spawns[g])
                    if z then
                        zones[z] = (zones[z] or 0) + 1
                        if not zone or zones[z] > zones[zone] then zone = z end
                    end
                end
                mx, my = mx / #group, my / #group
                local best, centre
                for _, g in ipairs(group) do
                    local s = spawns[g]
                    local d = (s.x - mx) ^ 2 + (s.y - my) ^ 2
                    if zoneOf(s) == zone and (not best or d < best) then best, centre = d, s end
                end
                if zone and not SKIP_ZONES[zone] then
                    out[#out + 1] = { count = count, spacing = gaps / #group / sqrt(count / #group), zone = zone, at = centre }
                end
            end
        end
    end
    return out
end

local function usualChances(mobs, field)
    local all = {}
    for _, m in ipairs(mobs) do
        for _, d in ipairs(m[field]) do
            local u = all[d[1]]
            if not u then u = { list = {}, sum = 0, corpses = 0 }; all[d[1]] = u end
            if d[3] == 0 then u.list[#u.list + 1] = d[2]
            else u.sum, u.corpses = u.sum + d[2] * d[3], u.corpses + d[3] end
        end
    end
    for _, u in pairs(all) do
        table.sort(u.list)
        u.n = #u.list
        u.chance = u.n > 0 and u.list[floor(u.n / 2) + 1] or u.sum / u.corpses
        u.list = nil
    end
    return all
end

--- A drop's believable chance, or nil to leave it out (World.Settle).
local function settle(d, item, sources, u)
    local quality, class, chance, corpses = item[2] or 0, item[5], d[2], d[3]
    local world = (quality >= 2 or class == 2 or class == 4) and sources >= WORLD_SOURCES
    local most = world and u.n >= 5 and u.chance * WORLD_SPREAD or 1
    if corpses > 0 then
        if u.n == 0 and u.corpses < MIN_CORPSES then return nil end
        local settled = blend(u.chance, CHANCE_WEIGHT, chance, corpses)
        return corpses < WORLD_CORPSES and min(settled, most) or settled
    end
    if quality >= 2 and chance > MAX_UNCOUNTED then return nil end
    if not world then return chance end
    if u.n < 5 then return chance <= MAX_UNCOUNTED / 10 and chance or nil end
    return min(chance, most)
end

--- Every farm in FarmFinder's form, best spots of both sides. FD: forever-db's tables. price(id): its AH price and sales
--- a day, or nil. vendor(id): what a vendor pays, or nil. hostile: { A = {[uiMap]}, H = ... }, zones left out for a side.
--- pause(): called often, so the work can be spread over frames.
function FarmData.Compute(FD, price, vendor, hostile, pause)
    for _, name in ipairs(NEEDED) do
        if type(FD[name]) ~= "table" then return nil, "forever-db has no table '" .. name .. "': its format has changed" end
    end
    local npc, nfac, nsvc, item = FD.npc, FD.nfac, FD.nsvc, FD.item
    local steps = 0
    local function step(n) steps = steps + (n or 1); if steps >= 200 then steps = 0; pause() end end

    local kinds, sources = {}, {}
    for id, row in pairs(FD.drop) do
        sources[id] = #row / 2
        for i = 1, #row - 1, 2 do kinds[row[i]] = (kinds[row[i]] or 0) + 1 end
        step(#row / 20)
    end
    local function attackable(id)
        if not nfac[id] then return true end
        return nfac[id] == "AH" and (kinds[id] or 0) >= 10 and not npc[id][1]:find("Bruiser$")
    end

    -- Spawns, and how many kinds of mob share each point.
    local atPoint, points = {}, {}
    for id in pairs(npc) do
        local had, list = {}, {}
        for _, g in ipairs(FD.spw["c" .. id] or {}) do
            if g[1] == 0 or g[1] == 1 then
                for i = 2, #g - 1, 2 do
                    local k = (g[1] * 1e5 + g[i] + 5e4) * 1e5 + g[i + 1] + 5e4
                    if not had[k] then
                        had[k] = true
                        atPoint[k] = (atPoint[k] or 0) + 1
                        list[#list + 1] = { c = g[1], x = g[i], y = g[i + 1], k = k }
                    end
                end
            end
        end
        if #list > 0 then points[id] = list; step(#list / 10) end
    end

    local bounds = {}
    for _, b in pairs(FD.umaa) do bounds[b[1]] = { c = b[2], x0 = b[8], y0 = b[9], x1 = b[11], y1 = b[12] } end

    local mobs, byId = {}, {}
    for id, n in pairs(npc) do
        local ctype = FD.ctype[id]
        if points[id] and n[3] and n[4] and (n[5] or 0) == 0 and not nsvc[id] and attackable(id) and not (ctype and ctype[1] == "Critter") then
            local m = { id = id, n = n, drops = {}, skins = {} }
            mobs[#mobs + 1], byId[id] = m, m
        end
    end
    table.sort(mobs, function(a, b) return a.id < b.id end)

    local function farmable(id) return item[id] and item[id][5] ~= 12 end
    for id, row in pairs(FD.drop) do
        if farmable(id) then
            for i = 1, #row - 1, 2 do
                local m = byId[row[i]]
                if m and row[i + 1] > 0 then
                    local s = FD.seen["c" .. row[i]]
                    s = s and s[id]
                    m.drops[#m.drops + 1] = { id, row[i + 1] / 10000, s and s[2] or 0 }
                end
            end
        end
        step(#row / 20)
    end
    for id, row in pairs(FD.skin) do
        if farmable(id) then
            for i = 1, #row - 1, 2 do
                local m = byId[row[i]]
                if m and row[i + 1] > 0 then m.skins[#m.skins + 1] = { id, row[i + 1] / 10000, SKINNED_CORPSES } end
            end
        end
    end
    pause()
    local usualDrop = usualChances(mobs, "drops")
    pause()
    local usualSkin = usualChances(mobs, "skins")
    pause()

    -- Usual coin by level, from mobs with 10 kills or more.
    local coins = {}
    for _, m in ipairs(mobs) do
        local g = FD.gold[m.id]
        if g and (g[4] or 0) >= 10 then
            local l = floor((m.n[3] + m.n[4]) / 2)
            coins[l] = coins[l] or {}
            table.insert(coins[l], g[1])
        end
    end
    local function usualCoin(level)
        local near = {}
        for l = level - 2, level + 2 do for _, c in ipairs(coins[l] or {}) do near[#near + 1] = c end end
        table.sort(near)
        return near[floor(#near / 2) + 1] or 0
    end

    local sale, sell = {}, {}
    local function saleOf(id)
        if sale[id] == nil then
            local i = item[id]
            local quality, gear = i[2] or 0, i[5] == 2 or i[5] == 4
            local quote, sold
            if not (quality == 0 or (quality == 1 and gear)) then quote, sold = price(id) end
            sale[id] = quote and sold and sold > 0 and { quote * (1 - CUT), sold * MARKET_SHARE } or false
            local p = FD.iprice[id]
            sell[id] = vendor(id) or p and p[2] or 0
            step(5)
        end
        return sale[id], sell[id]
    end
    --- Copper a kill of one drop: the AH takes only so many a day, at a falling price, and a vendor gets the rest.
    local function worth(id, chance, killsADay)
        local s, v = saleOf(id)
        local units = killsADay * chance
        if not s or v >= s[1] then return chance * v end
        local ah = min(units, s[2])
        return (ah * s[1] * (1 - SLIDE * ah / (2 * s[2])) + (units - ah) * v) / killsADay
    end

    local farms = {}
    for _, m in ipairs(mobs) do
        local id, n = m.id, m.n
        local g = FD.gold[id]
        if #m.drops > 0 or #m.skins > 0 or g or FD.kxp[id] then
            -- A spawn's zone: that of the nearest of the mob's own zone-map points.
            local marks = {}
            for zone, pts in pairs(FD.spm["c" .. id] or {}) do
                local b = bounds[zone]
                if b then
                    for i = 1, #pts - 1, 2 do
                        marks[#marks + 1] = { zone, b.c, b.x1 - pts[i + 1] / 1000 * (b.x1 - b.x0), b.y1 - pts[i] / 1000 * (b.y1 - b.y0) }
                    end
                end
            end
            local function zoneOf(s)
                if s.zone == nil then
                    local best = huge
                    s.zone = false
                    for _, k in ipairs(marks) do
                        if k[2] == s.c then
                            local d = (k[3] - s.x) ^ 2 + (k[4] - s.y) ^ 2
                            if d < best then best, s.zone = d, k[1] end
                        end
                    end
                    step(#marks / 100)
                end
                return s.zone or nil
            end
            local spawns = points[id]
            for _, s in ipairs(spawns) do s.share = 1 / atPoint[s.k] end
            local spots = clusters(spawns, zoneOf)
            step(#spawns / 5)
            local respawn = type(FD.resp["c" .. id]) == "number" and FD.resp["c" .. id] or RESPAWN
            local drops
            local done = {}
            for _, side in ipairs({ "A", "H" }) do
                local spot, kph = nil, 0
                for _, c in ipairs(spots) do
                    if not hostile[side][c.zone] then
                        local k = min(3600 / (KILL_SECONDS + OTHER_SECONDS + c.spacing / RUN), 3600 * c.count / respawn)
                        if k > kph then spot, kph = c, k end
                    end
                end
                if spot and not done[spot] then
                    done[spot] = true
                    if not drops then
                        drops = {}
                        for _, d in ipairs(m.drops) do
                            local chance = settle(d, item[d[1]], sources[d[1]] or 0, usualDrop[d[1]])
                            if chance then drops[#drops + 1] = { d[1], chance } end
                        end
                    end
                    local killsADay, copper, skin, listed = kph * HOURS, 0, 0, {}
                    local coin, kills = g and g[1], g and g[4] or 0
                    if coin and not (coin == 0 and kills >= 3) then
                        copper = blend(usualCoin(floor((n[3] + n[4]) / 2)), COIN_WEIGHT, coin, kills)
                    end
                    for _, d in ipairs(drops) do
                        d[3] = worth(d[1], d[2], killsADay)
                        copper = copper + d[3]
                        if d[2] >= 0.01 then listed[#listed + 1] = d[1] .. ":" .. floor(d[2] * 10000 + 0.5) end
                    end
                    for _, d in ipairs(m.skins) do
                        skin = skin + worth(d[1], blend(usualSkin[d[1]].chance, CHANCE_WEIGHT, d[2], d[3]), killsADay)
                    end
                    table.sort(drops, function(a, b) if a[3] ~= b[3] then return a[3] > b[3] end return a[1] < b[1] end)
                    local best = {}
                    for i = 1, min(3, #drops) do if drops[i][3] > 0 then best[i] = drops[i][1] end end
                    local xp = {}
                    for level, x in pairs(FD.kxp[id] or {}) do
                        if type(level) == "number" and type(x) == "number" and FarmData.Believable(x, level, n[4]) then xp[#xp + 1] = level .. ":" .. x end
                    end
                    local b, at = bounds[spot.zone], spot.at
                    farms[#farms + 1] = { id = id, name = n[1], min = n[3], max = n[4], map = spot.zone,
                        x = floor((b.y1 - at.y) / (b.y1 - b.y0) * 1000 + 0.5) / 10, y = floor((b.x1 - at.x) / (b.x1 - b.x0) * 1000 + 0.5) / 10,
                        spawns = spot.count, walk = spot.spacing / RUN, respawn = respawn, copper = copper, skin = skin,
                        xp = table.concat(xp, ","), best = table.concat(best, ","), drops = "," .. table.concat(listed, ",") .. "," }
                    step(#drops / 5)
                end
            end
        end
    end
    return farms
end

--------------------------------------------------------------------------------------------
-- In the game
--------------------------------------------------------------------------------------------

local FRAME_MS = 8 -- work done a frame

local function clock() return debugprofilestop and debugprofilestop() or GetTime() * 1000 end

--- Your auction house's price(id) for Compute, from AHDB's history, and its last scan's time. nil without AHDB.
local function housePrices()
    local adb = _G.AuctionDB
    if type(adb) ~= "table" or type(adb.RecentHistory) ~= "function" or type(adb.SavedHouse) ~= "function" then return nil end
    local name = adb:PlayerHouse()
    local house = adb:SavedHouse(name)
    if type(house) ~= "table" or type(house.items) ~= "table" then return nil end
    local scan = 0
    for _, s in ipairs(house.scans or {}) do scan = max(scan, s[1] or 0) end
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
    end, scan
end

--- Loads forever-db (both parts when `full`) and works the farms out over some frames, then calls
--- done(farms or nil, what went wrong or { load = ms, longest load, compute = ms, longest slice, memory = MB, scan = time }).
function FarmData.Build(full, done)
    local loadAddOn = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
    local info = { memory = collectgarbage("count"), load = 0, longestLoad = 0, compute = 0, longest = 0 }
    local parts = { "ForeverDB", full and "ForeverDB_Full" or nil }
    local function start()
        local FD, big = _G.ForeverDB, full and _G.ForeverDBFull
        if type(FD) ~= "table" or type(FD.npc) ~= "table" or (full and type(big) ~= "table") then
            return done(nil, "that isn't forever-db by Fatedfr")
        end
        local tables = {}
        for _, name in ipairs(NEEDED) do tables[name] = big and big[name] or FD[name] end
        local price, scan = housePrices()
        info.scan = scan or 0
        local home = AskBot.FarmFinder.HOME
        local budget
        local work = coroutine.create(function()
            return FarmData.Compute(tables, price or function() end, AskBot.Prices.VendorSell, { A = home.Horde, H = home.Alliance },
                function() if clock() - budget >= FRAME_MS then coroutine.yield() end end)
        end)
        local function tick()
            budget = clock()
            local ok, farms, err = coroutine.resume(work)
            local took = clock() - budget
            info.compute, info.longest = info.compute + took, max(info.longest, took)
            if not ok then return done(nil, tostring(farms)) end
            if coroutine.status(work) ~= "dead" then return C_Timer.After(0, tick) end
            if not farms then return done(nil, err) end
            info.memory = (collectgarbage("count") - info.memory) / 1024
            done(farms, info)
        end
        tick()
    end
    local function loadNext(i)
        if not parts[i] then return start() end
        local t = clock()
        local ok, why = loadAddOn(parts[i])
        local took = clock() - t
        if not ok then return done(nil, parts[i] .. " can't be loaded (" .. tostring(why) .. ")") end
        info.load, info.longestLoad = info.load + took, max(info.longestLoad, took)
        C_Timer.After(0, function() loadNext(i + 1) end)
    end
    loadNext(1)
end

--- "/ab debug foreverdb" and "/ab debug foreverdb full": a trial of the above, with what it cost. The farms are then used
--- for this session if the planner service's aren't there.
function FarmData.Debug(full)
    local say = AskBot.Out.say
    say("Working out farms from forever-db" .. (full and ", both parts" or ", the small part") .. ". The game may freeze for a few seconds.")
    C_Timer.After(0.2, function()
        FarmData.Build(full, function(farms, info)
            if not farms then return say("Couldn't: " .. info .. ".") end
            say(string.format("%d farms. Loading %.0f ms (longest freeze %.0f ms), working out %.0f ms (longest %.0f ms a frame), %.0f MB more memory.",
                #farms, info.load, info.longestLoad, info.compute, info.longest, info.memory))
            if info.scan == 0 then say("No AHDB scan found, so drops count at vendor prices.") end
            AskBot.FarmFinder.UseLocal(farms, info.scan)
        end)
    end)
end
