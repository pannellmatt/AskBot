-- tools/build_farm_tables.lua: bakes FarmTables.lua (mobs, their best spots, drops, coin, XP and vendor prices) for the in-game
-- farm answers, from the installed forever-db addon (CurseForge 1807282, by Fatedfr: folders ForeverDB and ForeverDB_Full).
-- Run from the repository after a forever-db update:  luajit tools/build_farm_tables.lua "<...>/_forever_"
-- forever-db is GPL-3.0, its players' loot counts CC BY-SA 4.0: this also writes FarmTables-LICENSES.txt with their notices.
-- The rules are those of planner/service/AskBot.Planner.Core (World.cs, FarmRanker.cs, Guesses.cs), whose comments say why;
-- planner/build_world.lua describes the tables read.

local root = (arg[1] or "C:/Program Files (x86)/World of Warcraft/_forever_"):gsub("\\", "/"):gsub("/$", "")
local RARE = 0.0005 -- drops rarer than this are most of them, and written shorter: grouped by chance

local floor, min, sqrt, huge = math.floor, math.min, math.sqrt, math.huge
local KILL_SECONDS, OTHER_SECONDS, RUN, RESPAWN = 20, 4, 7, 300
local LINK, MIN_SPAWNS, SKINNED_CORPSES = 60, 3, 10
local CHANCE_WEIGHT, COIN_WEIGHT, MIN_CORPSES = 100, 10, 30
local MAX_UNCOUNTED, WORLD_SOURCES, WORLD_SPREAD, WORLD_CORPSES = 0.05, 50, 10, 300
local SKIP_ZONES = { [2521] = true, [2665] = true } -- a paid area
-- The other side's home zones, as in FarmFinder.lua.
local HOSTILE = {
    A = { [1411] = true, [1412] = true, [1420] = true, [1421] = true, [1413] = true, [1454] = true, [1456] = true, [1458] = true },
    H = { [1429] = true, [1426] = true, [1438] = true, [1436] = true, [1432] = true, [1439] = true, [1453] = true, [1455] = true, [1457] = true },
}

local function exists(p) local f = io.open(p, "rb"); if f then f:close() end; return f ~= nil end
local function load(folder)
    local dir = root .. "/Interface/AddOns/" .. folder
    if not exists(dir .. "/" .. folder .. ".toc") then
        error("The addon forever-db by Fatedfr isn't installed (folder " .. folder .. " is missing). Get it from "
            .. "curseforge.com/wow/addons/forever-db: the ForeverDB addon by foreverdb.net is a different one.", 0)
    end
    for line in io.lines(dir .. "/" .. folder .. ".toc") do
        local file = line:match("^%s*([^#%s].-%.lua)%s*$")
        if file and not file:match("_API%.lua$") then
            local f, err = loadfile(dir .. "/" .. file)
            if not f then error("Can't read " .. file .. ": " .. tostring(err), 0) end
            f()
        end
    end
end
load("ForeverDB"); load("ForeverDB_Full")
local function versionOf(folder)
    for line in io.lines(root .. "/Interface/AddOns/" .. folder .. "/" .. folder .. ".toc") do
        local v = line:match("^## Version:%s*(%S+)")
        if v then return v end
    end
end
local version = versionOf("ForeverDB")
if version ~= versionOf("ForeverDB_Full") then error("ForeverDB and ForeverDB_Full are different versions: update both", 0) end
local D, F = ForeverDB, ForeverDBFull
if type(D) ~= "table" or type(F) ~= "table" then error("The installed ForeverDB isn't forever-db by Fatedfr", 0) end
local function tbl(name)
    local t = F[name] or D[name]
    if type(t) ~= "table" then error("forever-db has no table '" .. name .. "': its format has changed", 0) end
    return t
end
local npc, nfac, nsvc, drop, seen, skin = tbl("npc"), tbl("nfac"), tbl("nsvc"), tbl("drop"), tbl("seen"), tbl("skin")
local gold, kxp, resp, spw, spz, umaa, umap = tbl("gold"), tbl("kxp"), tbl("resp"), tbl("spw"), tbl("spz"), tbl("umaa"), tbl("umap")
local agrid, area = tbl("agrid"), tbl("area")
local item, iinfo, iprice, ctype = tbl("item"), tbl("iinfo"), tbl("iprice"), tbl("ctype")

local bounds, mapOf = {}, {}
for _, b in pairs(umaa) do
    mapOf[b[3]] = b[1]
    bounds[b[1]] = { cont = b[2], x0 = b[8], y0 = b[9], x1 = b[11], y1 = b[12] }
end

-- The zone map of a world point, from the area grid; nil where the grid is blank or the zone has no map.
local gridRows = {}
local function zoneAt(cont, x, y)
    local g = agrid[cont]
    if not g then return nil end
    local key = cont .. ":" .. math.floor((g.o - x) / g.c)
    local row = gridRows[key]
    if not row then
        row = {}
        for id, n in (g.z[math.floor((g.o - x) / g.c)] or ""):gmatch("(%d+)%*(%d+)") do
            for _ = 1, tonumber(n) do row[#row + 1] = tonumber(id) end
        end
        gridRows[key] = row
    end
    local id = row[math.floor((g.o - y) / g.c) + 1]
    for _ = 1, 9 do
        local a = area[id]
        if not a then return nil end
        if a[3] == 0 then return mapOf[id] end
        id = a[3]
    end
end

-- A database spawn point listed for several mobs holds one of them at a time: each gets a share of it.
local atPoint = {}
local function eachSpawn(id, f)
    local had = {}
    for _, g in ipairs(spw["c" .. id] or {}) do
        if g[1] == 0 or g[1] == 1 then -- the open world: other numbers are dungeons, raids and battlegrounds
            for i = 2, #g - 1, 2 do
                local key = g[1] .. ":" .. g[i] .. ":" .. g[i + 1]
                if not had[key] then had[key] = true; f(g[1], g[i], g[i + 1], key) end
            end
        end
    end
end
for id in pairs(npc) do eachSpawn(id, function(_, _, _, key) atPoint[key] = (atPoint[key] or 0) + 1 end) end

-- "AH" is both townsfolk and the yellow-named mobs anyone can attack (boars, plainstriders). Only the latter have a real
-- loot table: 10 or more items, against at most 9 for town guards and the like.
local lootKinds = {}
for _, row in pairs(drop) do for i = 1, #row - 1, 2 do lootKinds[row[i]] = (lootKinds[row[i]] or 0) + 1 end end
local function attackable(id)
    if not nfac[id] then return true end
    -- The goblin towns' guards: killing them costs reputation, and one kind has 10 items listed.
    return nfac[id] == "AH" and (lootKinds[id] or 0) >= 10 and not npc[id][1]:find("Bruiser$")
end


local function blend(usual, weight, seen, count) return (weight * usual + count * seen) / (weight + count) end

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

local mobs, byId = {}, {}
for id, n in pairs(npc) do
    if n[3] and n[4] and attackable(id) and not nsvc[id] then
        local marks, spawns = {}, {}
        for zone, pts in pairs(spz["c" .. id] or {}) do
            local b = bounds[zone]
            for i = 1, b and #pts - 1 or 0, 2 do
                marks[#marks + 1] = { zone, b.cont, b.x1 - pts[i + 1] / 1000 * (b.x1 - b.x0), b.y1 - pts[i] / 1000 * (b.y1 - b.y0) }
            end
        end
        eachSpawn(id, function(cont, x, y, key)
            local zone, best = zoneAt(cont, x, y), huge
            local b = bounds[zone]
            -- The grid has a few areas under a zone whose map doesn't reach them.
            if b and (x < b.x0 or x > b.x1 or y < b.y0 or y > b.y1) then zone = nil end
            if not zone then
                for _, k in ipairs(marks) do
                    local d = k[2] == cont and (k[3] - x) ^ 2 + (k[4] - y) ^ 2
                    if d and d < best then best, zone = d, k[1] end
                end
            end
            if zone and not SKIP_ZONES[zone] then spawns[#spawns + 1] = { c = cont, x = x, y = y, zone = zone, share = 1 / atPoint[key] } end
        end)
        if #spawns > 0 then
            local m = { id = id, n = n, spawns = spawns, drops = {}, skins = {} }
            mobs[#mobs + 1], byId[id] = m, m
        end
    end
end
table.sort(mobs, function(a, b) return a.id < b.id end)

-- Quest items only drop on the quest.
local function farmable(id)
    local i, x = item[id], iinfo[id]
    return i and i[5] ~= 12 and not (x and x[1] == 4)
end
local function drops(source, field, corpsesOf)
    for id, row in pairs(source) do
        for i = 1, farmable(id) and #row - 1 or 0, 2 do
            local m = byId[row[i]]
            if m and row[i + 1] > 0 then table.insert(m[field], { id, row[i + 1] / 10000, corpsesOf(row[i], id) }) end
        end
    end
end
drops(drop, "drops", function(mob, id) local s = seen["c" .. mob]; s = s and s[id]; return s and s[2] or 0 end)
drops(skin, "skins", function() return SKINNED_CORPSES end)
local usualDrop, usualSkin = usualChances(mobs, "drops"), usualChances(mobs, "skins")

-- Usual coin by level, from mobs with 10 kills or more.
local coins = {}
for _, m in ipairs(mobs) do
    local g, l = gold[m.id], floor((m.n[3] + m.n[4]) / 2)
    if g and (g[4] or 0) >= 10 then coins[l] = coins[l] or {}; table.insert(coins[l], g[1]) end
end
local function coinOf(m)
    local g, near = gold[m.id], {}
    if not g or (g[1] == 0 and (g[4] or 0) >= 3) then return 0, g and g[4] or 0 end
    local level = floor((m.n[3] + m.n[4]) / 2)
    for l = level - 2, level + 2 do for _, c in ipairs(coins[l] or {}) do near[#near + 1] = c end end
    table.sort(near)
    return blend(near[floor(#near / 2) + 1] or 0, COIN_WEIGHT, g[1], g[4] or 0), g[4] or 0
end

local function short(n, places) return (string.format("%." .. places .. "f", n):gsub("(%..-)0+$", "%1"):gsub("%.$", "")) end
local rows, used, kept = {}, {}, 0
for _, m in ipairs(mobs) do
    local n, t = m.n, ctype[m.id]
    if (n[5] or 0) == 0 and not (t and t[1] == "Critter") and (#m.drops > 0 or #m.skins > 0 or gold[m.id] or kxp[m.id]) then
        local respawn = type(resp["c" .. m.id]) == "number" and resp["c" .. m.id] or RESPAWN
        local spots, had = {}, {}
        local all = clusters(m.spawns, function(s) return s.zone end)
        for _, side in ipairs({ "A", "H" }) do
            local spot, kph = nil, 0
            for _, c in ipairs(all) do
                local k = HOSTILE[side][c.zone] and 0 or min(3600 / (KILL_SECONDS + OTHER_SECONDS + c.spacing / RUN), 3600 * c.count / respawn)
                if k > kph then spot, kph = c, k end
            end
            if spot and not had[spot] then
                had[spot] = true
                local b, at = bounds[spot.zone], spot.at
                spots[#spots + 1] = table.concat({ spot.zone, short((b.y1 - at.y) / (b.y1 - b.y0) * 100, 1), short((b.x1 - at.x) / (b.x1 - b.x0) * 100, 1),
                    short(spot.count, 1), short(spot.spacing / RUN, 2) }, ",")
            end
        end
        if #spots > 0 then
            local function list(from, chanceOf, rare)
                local out = {}
                table.sort(from, function(a, b) return a[1] < b[1] end)
                for _, d in ipairs(from) do
                    local chance = chanceOf(d)
                    local hundredths = chance and floor(chance * 10000 + 0.5) or 0
                    if hundredths > 0 then
                        used[d[1]], kept = true, kept + 1
                        if rare and chance < RARE then
                            rare[hundredths] = rare[hundredths] or {}
                            table.insert(rare[hundredths], d[1])
                        else
                            out[#out + 1] = d[1] .. ":" .. short(chance * 100, 2)
                        end
                    end
                end
                return table.concat(out, ",")
            end
            local xp = {}
            for level, x in pairs(kxp[m.id] or {}) do if type(level) == "number" and type(x) == "number" then xp[#xp + 1] = { level, x } end end
            table.sort(xp, function(a, b) return a[1] < b[1] end)
            for i, x in ipairs(xp) do xp[i] = x[1] .. ":" .. short(x[2], 1) end
            local coin, kills = coinOf(m)
            local rare = {}
            rows[#rows + 1] = { rare, table.concat({ m.id, (n[1]:gsub("|", " ")), n[3], n[4], respawn, short(coin, 1), kills, table.concat(xp, ","), table.concat(spots, ";"),
                list(m.skins, function(d) return blend(usualSkin[d[1]].chance, CHANCE_WEIGHT, d[2], d[3]) end),
                list(m.drops, function(d) return settle(d, item[d[1]], #(drop[d[1]] or {}) / 2, usualDrop[d[1]]) end, rare) }, "|") }
        end
    end
end
if #rows < 500 then error("Only " .. #rows .. " mobs found: forever-db's format has changed", 0) end

local items = {}
for id in pairs(used) do
    local i, x, p = item[id], iinfo[id], iprice[id]
    local quality, gear = i[2] or 0, i[5] == 2 or i[5] == 4
    items[#items + 1] = { id, id .. ":" .. (p and p[2] or "?") .. ((quality == 0 or (quality == 1 and gear) or (x and x[1] == 1)) and "v" or "") }
end
table.sort(items, function(a, b) return a[1] < b[1] end)
local place, lines = {}, {}
for i, x in ipairs(items) do place[x[1]] = i end
for i, r in ipairs(rows) do
    local groups = {}
    for hundredths = 1, 5 do
        local last, steps = 0, {}
        for _, id in ipairs(r[1][hundredths] or {}) do steps[#steps + 1] = place[id] - last; last = place[id] end
        if #steps > 0 then groups[#groups + 1] = hundredths .. ":" .. table.concat(steps, ",") end
    end
    rows[i] = string.format("%q", r[2] .. "|" .. table.concat(groups, ";"))
end
for i = 1, #items, 40 do
    local part = {}
    for j = i, min(#items, i + 39) do part[#part + 1] = items[j][2] end
    lines[#lines + 1] = '"' .. table.concat(part, ",") .. '"'
end

local f = assert(io.open("FarmTables.lua", "wb"))
f:write("-- Generated by tools/build_farm_tables.lua from forever-db ", version, "; do not edit.\n",
    "-- forever-db is by Fatedfr (https://github.com/foreverfraddons/forever-db, GPL-3.0). The loot counts behind its chances and coin are by Drop Tables contributors\n",
    "-- (https://github.com/valcheffnet/DropTables, CC BY-SA 4.0), changed here: blended with usual chances and trimmed. All notices are in\n",
    "-- FarmTables-LICENSES.txt.\n",
    "-- mobs: id|name|min level|max level|respawn seconds|coin|kills behind it|XP seen, \"level:xp,..\"|best spot for each side, \"uiMapId,x,y,mobs there,\n",
    "--   seconds' run to the next;..\"|skinning, \"item:% ,..\"|drops, \"item:%,..\"|\n",
    "--   drops under 0.05%, \"hundredths of a %:place in items,steps to the next places,..;..\"\n",
    "-- items: what a vendor pays, \"item:copper\" (? = not known), with v when it's never worth the AH\n",
    "local _, AskBot = ...\nAskBot.FarmTables = { version = ", string.format("%q", version), ",\nmobs = {\n", table.concat(rows, ",\n"), "\n},\nitems = {\n", table.concat(lines, ",\n"), "\n} }\n")
local size = f:seek("cur")
f:close()

do
    local dir = root .. "/Interface/AddOns/ForeverDB/"
    local out = assert(io.open("FarmTables-LICENSES.txt", "wb"))
    out:write("FarmTables.lua is made from forever-db by Fatedfr (https://github.com/foreverfraddons/forever-db), under the GNU GPL v3 (LICENSE.md).\n",
        "AskBot changed the data: only ordinary mobs, their best spots, drops, coin, XP and vendor prices, with chances blended and trimmed\n",
        "(tools/build_farm_tables.lua). The Drop Tables part stays under CC BY-SA 4.0. forever-db's own notices follow, for all of its data.\n")
    for _, name in ipairs({ "LICENSE-DATA.txt", "LICENSE-DropTables.txt", "LICENSE-AllTheThings.txt", "LICENSE-pfQuest.txt" }) do
        local l = assert(io.open(dir .. name, "rb"))
        out:write("\n", ("="):rep(100), "\n", name, "\n", ("="):rep(100), "\n\n", (l:read("*a"):gsub("\r\n", "\n")))
        l:close()
    end
    out:close()
end
print(string.format("FarmTables.lua: %d mobs, %d drops, %d items, %.0f KB (forever-db %s)", #rows, kept, #items, size / 1024, version))
