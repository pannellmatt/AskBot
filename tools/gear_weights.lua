-- tools/gear_weights.lua: prints Gear.lua's specs, weights and class rules as JSON, for tools/build_gear.js, so the planner's
-- Upgrade Finder scores levelling gear exactly as AskBot does in game.   luajit tools/gear_weights.lua
local AskBot = { Data = {} }
QuestieDB = setmetatable({}, { __index = function() return setmetatable({}, { __index = function() return nil end }) end })
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
local here = arg[0]:match("^(.*)[/\\]") or "."
assert(loadfile(here .. "/../Gear.lua"))("AskBot", AskBot)
local Gear = AskBot.Gear
local function sorted(t) local k = {} for x in pairs(t) do k[#k + 1] = x end table.sort(k, function(a, b) return tostring(a) < tostring(b) end) return k end
local out = {}
for _, class in ipairs(sorted(Gear.SPECS)) do
    local specs, weapons = {}, {}
    for i, s in ipairs(Gear.SPECS[class]) do
        local w = {}
        for _, k in ipairs(sorted(s.weights)) do w[#w + 1] = string.format("%q:%s", k, s.weights[k]) end
        specs[i] = string.format('{"name":%q,"weights":{%s}}', s.name, table.concat(w, ","))
    end
    for _, id in ipairs(sorted(Gear.WEAPONS[class])) do weapons[#weapons + 1] = string.format("%q", Gear.WEAPON_NAMES[id]) end
    out[#out + 1] = string.format('%q:{"default":%d,"specs":[%s],"weapons":[%s],"armor":[%d,%d],"shield":%s,"dual":%s}', class,
        Gear.SPECS[class].default, table.concat(specs, ","), table.concat(weapons, ","), Gear.ARMOR[class][1], Gear.ARMOR[class][2],
        tostring(Gear.SHIELDS[class] or false), tostring(Gear.DUAL_WIELD[class] or false))
end
print("{" .. table.concat(out, ",\n") .. "}")
