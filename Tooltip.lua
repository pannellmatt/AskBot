-- Tooltip.lua
-- Item tooltips get up to two AskBot lines (option tooltipLines; the second may also be "Made with Alchemy 90"):
--   "AskBot: upgrade, +12% for Arms"  /  "AskBot: not an upgrade (-5%)"   (gear only)
--   "Drops from Defias Pillager (Westfall)"  /  "Sold by Tharynn Bouden (Elwynn Forest)"
-- The second only when an item comes from 1-3 places (else it's noise: Linen Cloth drops from
-- hundreds of mobs). Only GameTooltip and ItemRefTooltip (chat links) get them.

local _, AskBot = ...
local D = AskBot.Data
local GA = AskBot.GearAnswers
local Tip = {}
AskBot.Tooltip = Tip

local GREEN, GREY, ORANGE, RED = "|cff40ff40", "|cff9d9d9d", "|cffff8040", "|cffff6060"
local PREFIX = "|cffffd100AskBot:|r "
local MAX_SOURCES = 3

-- Caches, cleared when your gear, level or talents change (upgrades) or never (sources).
local specCache, currentCache, upgradeCache, sourceCache = nil, nil, {}, {}

function Tip.Reset()
    specCache, currentCache, upgradeCache = nil, nil, {}
end

local function wearing(link)
    if not GetInventoryItemLink then return false end
    for slot = 1, 19 do
        if GetInventoryItemLink("player", slot) == link then return true end
    end
    return false
end

--- "AskBot: upgrade, +12% for Arms", or nil (not gear, worn, stats not loaded yet).
--- Scores the link itself, so a random suffix ("of the Bear") counts.
function Tip.UpgradeLine(link)
    local cached = upgradeCache[link]
    if cached ~= nil then return cached or nil end
    local id = tonumber(link:match("item:(%d+)"))
    if not id or not GA.isGear(id) then upgradeCache[link] = false; return nil end
    if wearing(link) then return nil end
    local G = AskBot.Gear
    local _, classFile = UnitClass("player")
    local level = UnitLevel("player") or 1
    specCache = specCache or { G.Spec(classFile, {}) }
    local spec = specCache[1]
    if not spec then return nil end
    local group, req, needs, cannot = G.Check(id, classFile, level, G.Skills(), true)
    local line
    if not group then
        line = (cannot and cannot ~= "") and (PREFIX .. RED .. "your class can't use " .. cannot .. "|r") or false
    else
        local score = G.Score(link, spec.weights, group == "ranged")
        if not score then return nil end -- stats not loaded yet; the next showing tries again
        currentCache = currentCache or G.Current(spec.weights, classFile)
        local cur = currentCache[group]
        if not cur then
            line = PREFIX .. GREY .. "an off hand doesn't fit your two-hander|r"
        else
            local r = { gain = score - cur.score, current = cur.score }
            if GA.beatsWorn(r) then
                line = PREFIX .. GREEN .. "upgrade" .. (cur.score > 0 and (", " .. GA.gainText(r.gain, r.current)) or ", fills an empty slot")
                    .. "|r" .. GREY .. " for " .. spec.name .. "|r"
            else
                line = PREFIX .. GREY .. "not an upgrade (" .. GA.gainText(r.gain, r.current) .. ")|r"
            end
            if req and req > level and not (needs and needs:find(" at ")) then line = line .. GREY .. " (at " .. req .. ")|r" end
            if needs then line = line .. ORANGE .. " (" .. needs .. ")|r" end
        end
    end
    upgradeCache[link] = line
    return line or nil
end

local function npcLabel(npcId)
    local name = NpcDB.name(npcId)
    if not name then return nil end
    local area = D.SpawnArea(NpcDB.spawns(npcId))
    return name .. (area and (GREY .. " (" .. area .. ")|r") or "")
end

--- "Drops from X (Zone)" / "Sold by X (Zone)", or nil when it comes from no or many places.
--- AtlasLoot's bosses first (they carry the instance and drop rate), then QuestieDB.
function Tip.SourceLine(id)
    local cached = sourceCache[id]
    if cached ~= nil then return cached or nil end
    local line = false
    local L = AskBot.Loot
    local bosses = L and L.byItem and L.byItem[id]
    if bosses and #bosses > 0 and #bosses <= MAX_SOURCES then
        local s = bosses[1]
        local where = s.boss.instance and s.boss.instance.name or "?"
        -- AtlasLoot lists trash loot as a boss called "Trash" (or "Trash Mobs").
        if s.boss.name:lower():match("^trash") then
            line = "Drops from trash mobs in " .. where
        else
            line = "Drops from " .. s.boss.name .. GREY .. " (" .. where .. ")|r"
        end
        line = line
            .. AskBot.Out.formatRate(s.rate) .. (#bosses > 1 and (GREY .. " +" .. (#bosses - 1) .. " more|r") or "")
    end
    if not line then
        local drops = ItemDB.npcDrops and ItemDB.npcDrops(id)
        if type(drops) == "table" and #drops > 0 and #drops <= MAX_SOURCES then
            local label = npcLabel(drops[1])
            if label then
                line = "Drops from " .. label .. AskBot.Out.formatRate(L and L.DropRate and L.DropRate(drops[1], id))
                    .. (#drops > 1 and (GREY .. " +" .. (#drops - 1) .. " more|r") or "")
            end
        end
    end
    if not line then
        local vendors = ItemDB.vendors and ItemDB.vendors(id)
        if type(vendors) == "table" and #vendors > 0 and #vendors <= MAX_SOURCES * 2 then
            -- Your faction's vendors (or neutral ones) only.
            local mine, ok = D.PlayerFaction and D.PlayerFaction(), {}
            for _, npc in ipairs(vendors) do
                local f = NpcDB.friendlyToFaction(npc)
                if not mine or not f or f:find(mine, 1, true) then ok[#ok + 1] = npc end
            end
            if #ok > 0 and #ok <= MAX_SOURCES then
                local label = npcLabel(ok[1])
                if label then line = "Sold by " .. label .. (#ok > 1 and (GREY .. " +" .. (#ok - 1) .. " more|r") or "") end
            end
        end
    end
    if not line then
        local crafts = AskBot.Crafts and AskBot.Crafts.byItem and AskBot.Crafts.byItem[id]
        if crafts then line = "Made with " .. crafts[1].prof .. " " .. crafts[1].learn end
    end
    if line then line = PREFIX .. line end
    if D.status == "ready" then sourceCache[id] = line end -- before the index is ready, names may be missing
    return line or nil
end

local busy = false
local function onItem(tooltip)
    if busy or not AskBot.Option("tooltipLines") then return end
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    local _, link = tooltip:GetItem()
    if type(link) ~= "string" or (issecretvalue and issecretvalue(link)) then return end
    local id = tonumber(link:match("item:(%d+)"))
    if not id then return end
    busy = true -- scoring reads other items' tooltip data; don't recurse into ourselves
    local ok, err = pcall(function()
        local up = Tip.UpgradeLine(link)
        local src = Tip.SourceLine(id)
        if up then tooltip:AddLine(up) end
        if src then tooltip:AddLine(src) end
        if up or src then tooltip:Show() end
    end)
    busy = false
    if not ok and geterrorhandler then geterrorhandler()("AskBot tooltip: " .. tostring(err)) end
end
Tip.OnItem = onItem

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
-- pcall: a client without one of these errors on registering it (Forever has no TRADE_SKILL_UPDATE).
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "CHARACTER_POINTS_CHANGED", "SKILL_LINES_CHANGED" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event)
    if event ~= "PLAYER_LOGIN" then return Tip.Reset() end
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItem)
    else
        for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
            if tt and tt.HookScript then tt:HookScript("OnTooltipSetItem", onItem) end
        end
    end
end)
