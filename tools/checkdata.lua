-- Release check: is AskBot's baked data behind the addons it was baked from?
--   luajit tools\checkdata.lua "<_forever_>\Interface\AddOns" [TrueshotLodge folder]
-- Compares RecipeData.lua's ForeverRecipes version with the installed ForeverRecipes, and (when a
-- TrueshotLodge folder is given, or TrueshotLodge is installed in AddOns) PetData.lua's TrueshotLodge
-- version with that copy's TOC, and FarmTables.lua's forever-db version with the installed one (folder ForeverDB).
-- Update those addons first: it can't see a version you haven't installed. Prints one line each; exits 1 when a bake is
-- behind (re-bake with the command it prints), 2 when ForeverRecipes or forever-db (or a TrueshotLodge folder you
-- named) isn't found, so a mistyped path can't pass, 0 otherwise. Only reads; writes nothing.
local addons, tslFolder = arg[1], arg[2]
if not addons then
    print("usage: luajit tools/checkdata.lua <AddOns folder> [TrueshotLodge folder]")
    os.exit(2)
end
local repo = (arg[0]:gsub("[/\\][^/\\]*$", "")) .. "/.."

local function firstLineVersion(path, source)
    local f = io.open(path, "rb")
    if not f then return nil end
    local line = f:read("*l") or ""
    f:close()
    return line:match("from " .. source:gsub("%-", "%%-") .. " (%S+);")
end

local function tocVersion(folder, name)
    for _, path in ipairs({ folder .. "/" .. name .. ".toc", folder .. "/../" .. name .. ".toc" }) do
        local f = io.open(path, "rb")
        if f then
            for line in f:lines() do
                local v = line:match("^## Version:%s*(%S+)")
                if v then f:close(); return v end
            end
            f:close()
        end
    end
end

-- Per dotted number: 2.12.0 is newer than 2.5.1 (same rule as AskBot.NewerVersion).
local function newer(a, b)
    local pa, pb = {}, {}
    for n in tostring(a):gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in tostring(b):gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

local behind, missing = false, false
local function check(label, file, source, installed, rebake, required)
    local baked = firstLineVersion(repo .. "/" .. file, source)
    if not installed then
        print(string.format("%-14s %s baked from %s %s; %s not found to compare%s", label, file, source, tostring(baked), source,
            required and " (check the path)" or ""))
        if required then missing = true end
    elseif not baked then
        print(string.format("%-14s %s has no version line; re-bake: %s", label, file, rebake)); behind = true
    elseif newer(installed, baked) then
        print(string.format("%-14s BEHIND: baked %s, installed %s. Re-bake: %s", label, baked, installed, rebake)); behind = true
    else
        print(string.format("%-14s ok: baked %s, installed %s", label, baked, installed))
    end
end

check("Recipes", "RecipeData.lua", "ForeverRecipes", tocVersion(addons .. "/ForeverRecipes", "ForeverRecipes"),
    "luajit tools/frbake.lua <AddOns>/ForeverRecipes RecipeData.lua", true)
check("Pet data", "PetData.lua", "TrueshotLodge",
    tocVersion(tslFolder or (addons .. "/TrueshotLodge"), "TrueshotLodge"),
    "luajit tools/tslbake.lua <TrueshotLodge data folder> <version> PetData.lua", tslFolder ~= nil)
check("Farms", "FarmTables.lua", "forever-db", tocVersion(addons .. "/ForeverDB", "ForeverDB"),
    'luajit tools/build_farm_tables.lua "<_forever_>"', true)
os.exit(missing and 2 or behind and 1 or 0)
