-- Farming.lua
-- Times your own kills and counts what they drop, for "/ab farm" and the planner's Grind and Farm pages, so kills
-- and gold an hour come from how you really play. Only solo, in the open world. Account-wide in AskBotDB.farm:
--   chars["Name-Realm"] = { class, level, t, kills = { [npcId] = { [your level] = { n, f, p, s, x, xs } } } }
--       n kills timed, taking f seconds of fighting in all;
--       p gaps from one kill to the next, s seconds in all: looting, running, resting and waiting included;
--       x kills whose XP was seen, xs their XP without the rested bonus;
--       b = the same six for kills with an extra buff on (food, elixirs, other players', world buffs), kept apart so
--       they don't pass for your usual pace or XP.
--   loot[npcId], skin[npcId] = { n = corpses, c = copper, i = { [itemId] = { times, count } } }
--   now, sessions = each stretch of farming, oldest first (now: the latest, still open or not yet filed):
--       { who, level, map = zone's uiMapID, x, y = middle of the kills in percent (p of them had a place), t = start, e = last kill (epoch), n = kills,
--       s = seconds without the breaks, c = copper looted, xp = XP without the rested bonus, r = that bonus, b = kills with
--       an extra buff on, mobs = { [npcId] = kills }, items = { [itemId] = count, skinned ones too } }
--       A new one starts after 10 minutes without a kill, in another zone, on another character or at /ab farm reset.
--       Under 10 kills it isn't kept.   names[npcId] = name of the mobs in them.
-- A gap over 3 minutes is a break, not farming. Gaps count only once 5 kills in a row came without a break, so
-- the odd kill on the way to a quest doesn't pass for a farming pace.

local _, AskBot = ...
local Out = AskBot.Out
local GOLD, GREY, say = Out.GOLD, Out.GREY, Out.say
local Farm = {}
AskBot.Farm = Farm

local BREAK, RUN, LONGEST_FIGHT = 180, 5, 300
local SESSION_GAP, SESSION_KILLS, MAX_SESSIONS = 600, 10, 500

-- The client can make values "secret" (unreadable to addons): treated as not there.
local function readable(v)
    if v ~= nil and issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function npcOf(guid)
    return type(guid) == "string" and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil
end

local function recording()
    if AskBot.Option("farmLog") == false then return false end
    if (IsInGroup and IsInGroup()) or (IsInInstance and IsInInstance()) then return false end
    return true
end

local function store()
    AskBotDB = AskBotDB or {}
    local f = AskBotDB.farm
    if type(f) ~= "table" then f = { v = 3 }; AskBotDB.farm = f end
    f.chars, f.loot, f.skin = f.chars or {}, f.loot or {}, f.skin or {}
    if (f.v or 1) < 3 then -- version 1 kept the rested bonus in the XP; 2 halved it with any rested XP left
        for _, c in pairs(f.chars) do
            for _, levels in pairs(c.kills) do for _, e in pairs(levels) do e.x, e.xs = 0, 0 end end
        end
        f.v = 3
    end
    return f
end

function Farm.CharKey()
    local realm = GetRealmName and GetRealmName() or ""
    return (UnitName("player") or "?") .. (realm ~= "" and ("-" .. realm) or "")
end

-- Extra buffs: ones that last 5 minutes or more and aren't your own spells. Shorter ones are procs, food being eaten and
-- the like. Buffs can't be read in combat, so they're noted before it, with when each runs out.
local LONG_BUFF = 300
local extraBuffs = {}

local function isOwnSpell(id, name)
    if id and IsPlayerSpell and IsPlayerSpell(id) then return true end
    -- By name, the game only knows spells in your own spellbook.
    if C_Spell and C_Spell.GetSpellInfo then return C_Spell.GetSpellInfo(name) ~= nil end
    return GetSpellInfo ~= nil and GetSpellInfo(name) ~= nil
end

local function readBuffs()
    local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not get or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then return end
    local found = {}
    for i = 1, 40 do
        local ok, a = pcall(get, "player", i, "HELPFUL")
        if not ok then return end
        if not a then break end
        local name, lasts, ends = readable(a.name), readable(a.duration), readable(a.expirationTime)
        if type(name) == "string" and type(lasts) == "number" and type(ends) == "number" and lasts >= LONG_BUFF
            and not isOwnSpell(readable(a.spellId), name) then
            found[#found + 1] = { name = name, ends = ends }
        end
    end
    extraBuffs = found
end

--- The names of the extra buffs you have on.
function Farm.ExtraBuffs()
    local on, now = {}, GetTime()
    for _, b in ipairs(extraBuffs) do if b.ends > now then on[#on + 1] = b.name end end
    return on
end

local function record(npc)
    local key, chars, level = Farm.CharKey(), store().chars, UnitLevel("player") or 0
    local c = chars[key] or { kills = {} }
    chars[key] = c
    c.class, c.level, c.t = select(2, UnitClass("player")), level, time and time() or 0
    c.kills[npc] = c.kills[npc] or {}
    local function new() return { n = 0, f = 0, p = 0, s = 0, x = 0, xs = 0 } end
    local e = c.kills[npc][level] or new()
    c.kills[npc][level] = e
    if #Farm.ExtraBuffs() == 0 then return e end
    e.b = e.b or new()
    return e.b
end

-- The saved stretch of farming, kept across a /reload.
local function closeSession()
    local f = store()
    local s = f.now
    f.now = nil
    if not s or (s.n or 0) < SESSION_KILLS then return end
    f.sessions = f.sessions or {}
    f.sessions[#f.sessions + 1] = s
    while #f.sessions > MAX_SESSIONS do table.remove(f.sessions, 1) end
end

--- The open one, if it's this character's and not over.
local function openSession()
    local s = store().now
    return s and time and s.who == Farm.CharKey() and time() - s.e <= SESSION_GAP and s or nil
end

local function zoneNow()
    local map = AskBot.Data.CurrentZoneMap()
    local pos = map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then return map end
    local x, y = pos.x, pos.y
    if pos.GetXY then x, y = pos:GetXY() end
    return map, readable(x), readable(y)
end

--- fight: how long this kill took, when known.
local function noteSession(npc, name, fight, buffed)
    if not time then return end
    local at, s, map, x, y = time(), openSession(), zoneNow()
    if s and map and s.map and s.map ~= map then s = nil end
    if not s then
        closeSession()
        s = { who = Farm.CharKey(), level = UnitLevel("player") or 0, map = map, t = at - math.floor(fight or 0), e = at,
            n = 0, s = 0, c = 0, xp = 0, r = 0, b = 0, mobs = {}, items = {} }
        store().now = s
    end
    s.map = s.map or map
    local gap = at - s.e
    s.s = s.s + ((s.n == 0 or gap > BREAK) and (fight or 0) or gap)
    s.n, s.e = s.n + 1, at
    if buffed then s.b = s.b + 1 end
    s.mobs[npc] = (s.mobs[npc] or 0) + 1
    if type(x) == "number" and type(y) == "number" and x > 0 and y > 0 then
        s.p = (s.p or 0) + 1 -- kills with a known place
        s.x = (s.x or 0) + (x * 100 - (s.x or 0)) / s.p
        s.y = (s.y or 0) + (y * 100 - (s.y or 0)) / s.p
    end
    if name then
        local f = store()
        f.names = f.names or {}
        f.names[npc] = name
    end
end

-- This session, for /ab farm. seen: what the game's events gave us, for /ab debug farm.
local session
local seen = { kills = 0, secret = 0, loot = 0, xp = 0 }
Farm.seen = seen
local function newSession() session = { kills = 0, fights = 0, fought = 0, gaps = 0, seconds = 0, copper = 0, items = {} } end
newSession()

local combatAt, lastKill         -- GetTime() of the fight's start and of the last kill
local run = {}                   -- the gaps of a run still shorter than RUN kills
local runKills = 0
local mine, dead, looted, names, nameOfNpc = {}, {}, {}, {}, {} -- by GUID: fought, died, corpse counted; names[name] = npcId

local function stopRun() run, runKills, lastKill = {}, 0, nil end

local function addGap(gap)
    gap.e.p, gap.e.s = gap.e.p + 1, gap.e.s + gap.seconds
    session.gaps, session.seconds = session.gaps + 1, session.seconds + gap.seconds
end

--- A corpse with nothing on it opens no loot window, but it's still a kill that dropped nothing.
local function countEmpty(guid, npc)
    if looted[guid] or not CanLootUnit then return end
    local ok, hasLoot = pcall(CanLootUnit, guid)
    if not ok or readable(hasLoot) ~= false then return end
    looted[guid] = true
    local t = store().loot
    t[npc] = t[npc] or { n = 0, c = 0, i = {} }
    t[npc].n = t[npc].n + 1
end

function Farm.OnKill(guid)
    local npc = npcOf(guid)
    if not npc or dead[guid] then return end
    dead[guid] = true
    if not recording() then return stopRun() end
    local now, e = GetTime(), record(npc)
    seen.kills = seen.kills + 1
    session.kills = session.kills + 1
    -- Several at once: each kill's time runs from the one before, so together they add up to the fight.
    local from = combatAt and math.max(combatAt, lastKill or 0)
    local fight = from and now - from <= LONGEST_FIGHT and now - from or nil
    if fight then
        e.n, e.f = e.n + 1, e.f + fight
        session.fights, session.fought = session.fights + 1, session.fought + fight
    end
    if lastKill and now - lastKill <= BREAK then
        runKills = runKills + 1
        local gap = { e = e, seconds = now - lastKill }
        if runKills >= RUN then
            for _, g in ipairs(run) do addGap(g) end
            run = {}
            addGap(gap)
        else
            run[#run + 1] = gap
        end
    else
        run, runKills = {}, 1
    end
    lastKill = now
    C_Timer.After(1.5, function() pcall(countEmpty, guid, npc) end)
    noteSession(npc, nameOfNpc[npc], fight, #Farm.ExtraBuffs() > 0)
end

local function noteTarget()
    if not (UnitExists and readable(UnitExists("target"))) then return end
    local guid = readable(UnitGUID("target"))
    local npc = npcOf(guid)
    if not npc then return end
    local name = readable(UnitName("target"))
    if type(name) == "string" then names[name], nameOfNpc[npc] = npc, name end
    if not combatAt then return end
    local tapped = UnitIsTapDenied and readable(UnitIsTapDenied("target"))
    mine[guid] = not tapped or nil
end

local function copperOf(text)
    text = readable(text)
    if type(text) ~= "string" then return 0 end
    local function n(fmt, word)
        fmt = type(fmt) == "string" and fmt:match("%%d%s*(.+)") or word
        return tonumber(text:match("(%d+)%s*" .. fmt:gsub("(%W)", "%%%1"))) or 0
    end
    return n(GOLD_AMOUNT, "Gold") * 10000 + n(SILVER_AMOUNT, "Silver") * 100 + n(COPPER_AMOUNT, "Copper")
end

local skinnedAt
function Farm.OnLoot()
    if not (GetNumLootItems and GetLootSourceInfo) or not recording() then return end
    local corpses = {}
    for slot = 1, GetNumLootItems() or 0 do
        local src = { GetLootSourceInfo(slot) }
        local link = GetLootSlotLink and readable(GetLootSlotLink(slot))
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        local copper = not id and copperOf((select(2, GetLootSlotInfo(slot)))) or 0
        for k = 1, #src, 2 do
            local guid, count = readable(src[k]), readable(src[k + 1])
            if npcOf(guid) then
                local c = corpses[guid] or { c = 0, i = {} }
                corpses[guid] = c
                if id then
                    c.i[id] = (c.i[id] or 0) + (tonumber(count) or 1)
                else
                    c.c = c.c + copper / (#src / 2) -- several corpses looted at once: shared out
                end
            end
        end
    end
    local skinning = skinnedAt and GetTime() - skinnedAt < 4
    for guid, c in pairs(corpses) do
        local once = skinning and guid .. "skin" or guid
        -- Reopening a corpse, or the second of the two loot events, counts nothing twice.
        if not looted[once] then
            looted[once] = true
            seen.loot = seen.loot + 1
            local npc, t = npcOf(guid), store()[skinning and "skin" or "loot"]
            local e = t[npc] or { n = 0, c = 0, i = {} }
            t[npc] = e
            e.n, e.c = e.n + 1, e.c + c.c
            session.copper = session.copper + c.c
            local s = openSession()
            if s then s.c = s.c + c.c end
            for id, count in pairs(c.i) do
                local i = e.i[id] or { 0, 0 }
                e.i[id] = i
                i[1], i[2] = i[1] + 1, i[2] + count
                session.items[id] = (session.items[id] or 0) + count
                if s then s.items[id] = (s.items[id] or 0) + count end
            end
        end
    end
end

-- "Young Wolf dies, you gain 45 experience.", from the client's own text; "(+22 exp Rested bonus)" may follow, counted in
-- the 45. Solo, a number in brackets can only be that bonus.
-- The game doesn't always tell it, so otherwise it's the rested XP the kill used up, at most half of what you got.
local pool           -- rested XP before the kill
local unsettled = {} -- XP messages of the last half second: { e, xp, bonus, text }

local function restedNow() return tonumber(readable(GetXPExhaustion and GetXPExhaustion())) or 0 end
local function notePool() if #unsettled == 0 then pool = restedNow() end end

local function settleXP()
    local now, list = restedNow(), unsettled
    unsettled = {}
    if #list == 0 then return end
    local used = pool and math.max(0, pool - now)
    for _, k in ipairs(list) do
        local bonus = k.bonus or math.min(k.xp / 2, used or now)
        if used then used = math.max(0, used - bonus) end
        k.e.x, k.e.xs = k.e.x + 1, k.e.xs + k.xp - bonus
        local s = openSession()
        if s then s.xp, s.r = s.xp + k.xp - bonus, s.r + bonus end
        store().xpText = string.format("%s [rested %s > %d]", k.text, pool or "?", now) -- the last one, to check the reading against
    end
    pool = now
end
local xpPattern
function Farm.OnXP(text)
    text = readable(text)
    if type(text) ~= "string" or not recording() then return end
    if not xpPattern then
        local f = type(COMBATLOG_XPGAIN_FIRSTPERSON) == "string" and COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."
        xpPattern = "^" .. f:gsub("%%%d%$", "%%"):gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    end
    local name, xp = text:match(xpPattern)
    local npc = name and names[name]
    xp = tonumber(xp)
    if not npc or not xp then return end
    seen.xp = seen.xp + 1
    local e = record(npc)
    local bonus = tonumber(text:match("%(%D-(%d+)"))
    if bonus and bonus >= xp then bonus = nil end
    unsettled[#unsettled + 1] = { e = e, xp = xp, bonus = bonus, text = text }
    C_Timer.After(0.5, settleXP)
end

--- What this session's loot is worth: the AH's price after its cut, or a vendor's if that's more.
local function lootValue()
    local P, total = AskBot.Prices, session.copper
    for id, count in pairs(session.items) do
        total = total + count * math.max((P.Sale(id) or 0) * 0.95, P.VendorSell(id) or 0)
    end
    return total
end

--- "/ab farm": how this session's killing has gone; "/ab farm reset" starts it again.
function Farm.Command(what)
    if what == "reset" then newSession(); stopRun(); closeSession(); return say("Farm timer started again.") end
    if AskBot.Option("farmLog") == false then return say("Kill timing is off (\"Time my kills\" in /ab options).") end
    if session.kills == 0 then
        return say("No kills timed yet this session. AskBot times them by itself while you're solo in the open world.")
    end
    local text = "This session: " .. GOLD .. session.kills .. "|r kills"
    if session.fights > 0 then text = text .. string.format(", %.1f s a fight", session.fought / session.fights) end
    if session.gaps < RUN - 1 then
        return say(text .. "." .. GREY .. " Kill " .. RUN .. " or more in a row, without a 3 minute break, for your pace and gold an hour.|r")
    end
    local pace = session.seconds / session.gaps
    say(text .. string.format(", %.1f s from kill to kill (looting, running and resting included).", pace))
    say("  " .. GOLD .. math.floor(3600 / pace + 0.5) .. "|r kills and "
        .. AskBot.Prices.Format(math.floor(lootValue() / session.kills * 3600 / pace)) .. " an hour"
        .. GREY .. " (coin, and loot at today's prices as if it all sells). /ab farm reset starts again.|r")
end

--- "/ab debug farm": does the game tell us what the timing needs?
function Farm.Debug()
    say(string.format("Farm events: %d kills counted, %d unreadable, %d corpses, %d XP messages; corpse check %s; %s.",
        seen.kills, seen.secret, seen.loot, seen.xp, CanLootUnit and "yes" or "missing",
        recording() and "recording" or "not recording (off, in a group or in an instance)"))
    local buffs = Farm.ExtraBuffs()
    say(GREY .. "  Extra buffs: " .. (#buffs > 0 and table.concat(buffs, ", ") or "none") .. "|r")
    if store().xpText then say(GREY .. "  Last XP message: " .. store().xpText .. "|r") end
end

local handlers = {
    PLAYER_REGEN_DISABLED = function() readBuffs(); notePool(); combatAt = GetTime(); noteTarget() end,
    -- The kill that ends a fight can be told just after it.
    PLAYER_REGEN_ENABLED = function()
        local was = combatAt
        C_Timer.After(1, function() if combatAt == was then combatAt = nil; mine = {} end end)
        readBuffs()
    end,
    UNIT_AURA = function(unit) if readable(unit) == "player" and not combatAt then readBuffs() end end,
    PLAYER_TARGET_CHANGED = noteTarget,
    PARTY_KILL = function(_, guid)
        if guid ~= nil and readable(guid) == nil then seen.secret = seen.secret + 1 end
        Farm.OnKill(readable(guid))
    end,
    -- Your pet's or a damage-over-time kill may come only as this, which tells of anyone's: yours if you fought it.
    UNIT_DIED = function(guid)
        guid = readable(guid)
        if guid and mine[guid] then Farm.OnKill(guid) end
    end,
    PLAYER_DEAD = stopRun,
    PLAYER_ENTERING_WORLD = function() stopRun(); dead, looted = {}, {}; readBuffs(); notePool() end,
    LOOT_READY = Farm.OnLoot,
    LOOT_OPENED = Farm.OnLoot,
    CHAT_MSG_COMBAT_XP_GAIN = Farm.OnXP,
    UNIT_SPELLCAST_SUCCEEDED = function(unit, _, spell)
        spell = readable(spell)
        if readable(unit) ~= "player" or not spell then return end
        local nameOf = C_Spell and C_Spell.GetSpellName or GetSpellInfo
        local name = nameOf and nameOf(spell)
        if name and name == nameOf(8613) then skinnedAt = GetTime() end
    end,
}
local frame = CreateFrame("Frame")
-- pcall: a client without one of these errors on registering it.
for event in pairs(handlers) do
    if event == "UNIT_AURA" and frame.RegisterUnitEvent then pcall(frame.RegisterUnitEvent, frame, event, "player")
    else pcall(frame.RegisterEvent, frame, event) end
end
frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if not handler then return end
    local ok, err = pcall(handler, ...)
    if not ok and geterrorhandler then geterrorhandler()("AskBot farming: " .. tostring(err)) end
end)
