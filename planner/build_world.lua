-- planner/build_world.lua: bakes world.json (mobs, spawns, drops, coin, kill XP) for the planner service's Grind and
-- Farm pages, from the installed forever-db addon (CurseForge 1807282, by Fatedfr: folders ForeverDB and
-- ForeverDB_Full). That data is GPL-3.0 / CC BY-SA 4.0: read here on this PC, never commit or ship what this writes.
-- Run:  luajit build_world.lua "<...>\_forever_" "<output file>"
--
-- The tables used (its API.md; checked against the files of 2026-12-23):
--   npc[id] = {name, title, min level, max level, rank (0 normal, 1 elite, 2 rare elite, 3 boss, 4 rare)}
--   nfac[id] = "A"/"H"/"AH" friendly to ("AH": also neutral, attackable ones); nsvc[id] = services
--   drop[item] = {npc, chance per 10,000 (0 = unknown), ...}   seen["c"..npc][item] = {drops, corpses looted}
--   skin[item] = {npc, chance per 10,000, ...}                 gold[npc] = {average copper, least, most, kills}
--   kxp[npc] = {[player level] = XP per kill}                  resp["c"..npc] = respawn seconds (few mobs)
--   spw["c"..npc] = {{continent, x, y, x, y, ...}}             world yards
--   spz["c"..npc] = {[uiMap] = {x, y, ...}}                    thousandths of the zone map
--                                                     under every zone map the point falls on: maps are rectangles that overlap
--   agrid[continent] = {o = origin, c = cell yards, z = {[row] = "area*cells,area*cells,..."}}   which area each cell is
--   area[id] = {name, continent, parent area (0 = a zone), ...}
--   umaa[..] = {uiMap, continent, area, -, -, -, -, x min, y min, z min, x max, y max, z max}
--   iprice[item] = {buy, sell}; iinfo[item][1] = binding (1 on pickup, 4 quest); item[id] = {name, quality, level, item level, class}
-- It has no quantity per drop and no mob health.
local root = assert(arg[1], "Pass the _forever_ folder"):gsub("\\", "/"):gsub("/$", "")
local target = assert(arg[2], "Pass the output file")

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

-- Zephras Isle is a paid area (as in build.lua).
local SKIP_ZONES = { [2521] = true, [2665] = true }

local function str(s) return '"' .. tostring(s):gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"' end
local function num(n) return n == math.floor(n) and string.format("%d", n) or string.format("%.3f", n) end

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

-- Each spawn's zone: from the area grid, else that of the nearest of the mob's own zone-map points, turned into world yards.
local function spawnsOf(id)
    local marks = {}
    for zone, pts in pairs(spz["c" .. id] or {}) do
        local b = bounds[zone]
        if b then
            for i = 1, #pts - 1, 2 do
                marks[#marks + 1] = { zone, b.cont, b.x1 - pts[i + 1] / 1000 * (b.x1 - b.x0), b.y1 - pts[i] / 1000 * (b.y1 - b.y0) }
            end
        end
    end
    local out = {}
    eachSpawn(id, function(cont, x, y, key)
        local best, zone = math.huge, zoneAt(cont, x, y)
        local known = zone ~= nil
        zone = zone or 0
        for _, m in ipairs(marks) do
            if not known and m[2] == cont then
                local d = (m[3] - x) ^ 2 + (m[4] - y) ^ 2
                if d < best then best, zone = d, m[1] end
            end
        end
        if not SKIP_ZONES[zone] then
            local b, mx, my = bounds[zone], 0, 0
            if b then mx, my = (b.y1 - y) / (b.y1 - b.y0) * 100, (b.x1 - x) / (b.x1 - b.x0) * 100 end
            out[#out + 1] = string.format("[%d,%d,%s,%s,%.1f,%.1f,%.3f]", zone, cont, num(x), num(y), mx, my, 1 / atPoint[key])
        end
    end)
    return out
end

-- "AH" is both townsfolk and the yellow-named mobs anyone can attack (boars, plainstriders). Only the latter have a real
-- loot table: 10 or more items, against at most 9 for town guards and the like.
local lootKinds = {}
for _, row in pairs(drop) do for i = 1, #row - 1, 2 do lootKinds[row[i]] = (lootKinds[row[i]] or 0) + 1 end end
local function attackable(id)
    if not nfac[id] then return true end
    -- The goblin towns' guards: killing them costs reputation, and one kind has 10 items listed.
    return nfac[id] == "AH" and (lootKinds[id] or 0) >= 10 and not npc[id][1]:find("Bruiser$")
end

local mobs, order = {}, {}
for id, n in pairs(npc) do
    if n[3] and n[4] and attackable(id) and not nsvc[id] then
        local s = spawnsOf(id)
        if #s > 0 then mobs[id] = { n = n, spawns = s, drops = {}, skin = {}, unknown = 0 }; order[#order + 1] = id end
    end
end
table.sort(order)

-- Quest items (class 12, quest-bound) only drop on the quest, so they're not income.
local used = {}
local function farmable(id)
    local i, x = item[id], iinfo[id]
    return i and i[5] ~= 12 and not (x and x[1] == 4)
end
for id, row in pairs(drop) do
    if farmable(id) then
        for i = 1, #row - 1, 2 do
            local m, chance = mobs[row[i]], row[i + 1]
            if m and chance == 0 then m.unknown = m.unknown + 1 end
            if m and chance > 0 then
                local s = seen["c" .. row[i]]; s = s and s[id]
                -- item, chance per 10,000, corpses behind it (0: from the databases, which don't say)
                m.drops[#m.drops + 1] = id .. "," .. num(chance) .. "," .. (s and s[2] or 0)
                used[id] = true
            end
        end
    end
end
for id, row in pairs(skin) do
    if farmable(id) then
        for i = 1, #row - 1, 2 do
            local m = mobs[row[i]]
            if m and row[i + 1] > 0 then m.skin[#m.skin + 1] = id .. "," .. num(row[i + 1]); used[id] = true end
        end
    end
end

local out, zones, n = {}, {}, 0
for _, id in ipairs(order) do
    local m, g = mobs[id], gold[id]
    if #m.drops > 0 or #m.skin > 0 or g or kxp[id] then
        n = n + 1
        local xp = {}
        for level, x in pairs(kxp[id] or {}) do if type(level) == "number" and type(x) == "number" then xp[#xp + 1] = level .. "," .. num(x) end end
        local t = ctype[id]
        out[n] = string.format('{"id":%d,"name":%s,"min":%d,"max":%d,"rank":%d,"type":%s,"coin":%s,"coinKills":%d,"respawn":%s,"unknown":%d,\n"xp":[%s],"spawns":[%s],\n"drops":[%s],"skin":[%s]}',
            id, str(m.n[1]), m.n[3], m.n[4], m.n[5] or 0, t and str(t[1]) or "null", g and num(g[1]) or "null", g and g[4] or 0,
            type(resp["c" .. id]) == "number" and num(resp["c" .. id]) or "null", m.unknown,
            table.concat(xp, ","), table.concat(m.spawns, ","), table.concat(m.drops, ","), table.concat(m.skin, ","))
    end
end
if n == 0 then error("No mobs found in forever-db: its format has changed", 0) end
for id, u in pairs(umap) do if u[3] == 3 and bounds[id] and not SKIP_ZONES[id] then zones[#zones + 1] = '"' .. id .. '":' .. str(u[1]) end end
local items = {}
for id in pairs(used) do
    local i, x, p = item[id], iinfo[id], iprice[id]
    -- name, quality, class, binding, vendor sell price (null: not listed), how many kinds of mob drop it
    items[#items + 1] = string.format('"%d":[%s,%d,%d,%d,%s,%d]', id, str(i[1]), i[2] or 0, i[5] or -1, x and x[1] or 0,
        p and p[2] and num(p[2]) or "null", #(drop[id] or {}) / 2)
end

-- Every item's name and quality, for the Auction Prices page.
local names = {}
for id, i in pairs(item) do
    if type(id) == "number" and type(i[1]) == "string" then names[#names + 1] = string.format('"%d":[%s,%d]', id, str(i[1]), i[2] or 0) end
end

-- Each quest's level and the level it can be taken at, for the Upgrade Finder.
local quests = {}
for id, q in pairs(tbl("quest")) do
    if type(q[2]) == "number" and type(q[3]) == "number" then quests[#quests + 1] = string.format('"%d":[%d,%d]', id, q[2], q[3]) end
end

local f = assert(io.open(target, "wb"))
f:write('{"build":', str(D.meta and D.meta.build or "?"), ',"zones":{', table.concat(zones, ","), '},\n"items":{', table.concat(items, ",\n"),
    '},\n"names":{', table.concat(names, ","), '},\n"quests":{', table.concat(quests, ","), '},\n"mobs":[', table.concat(out, ",\n"), "]}\n")
f:close()
print(string.format("world.json: %d mobs, %d items (forever-db %s)", n, #items, D.meta and D.meta.build or "?"))
