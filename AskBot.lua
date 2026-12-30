-- AskBot.lua
-- /askbot <question> (also /ab, /ask): answers "where is" questions from QuestieDB's data,
-- in chat, with clickable [pin] links and a TomTom (or built-in) waypoint for the best answer.
-- This file: start-up, events, slash commands, help and debug commands. The answers live in
-- the files before it in AskBot.toc.

local _, AskBot = ...
local D = AskBot.Data
local Out = AskBot.Out
local QUESTIEDB_CONTRACT, GOLD, GREY, say = Out.QUESTIEDB_CONTRACT, Out.GOLD, Out.GREY, Out.say
local useChatFrameOf, askerClass, askerLevel = Out.useChatFrameOf, Out.askerClass, Out.askerLevel
local clearPins, makeLink = Out.clearPins, Out.makeLink
local itemName, bagCount = AskBot.Quests.itemName, AskBot.Quests.bagCount
local itemLinkText, refreshPrices = AskBot.Quests.itemLinkText, AskBot.Quests.refreshPrices
local groupUnits = AskBot.Quests.groupUnits
local checkRares = AskBot.GearAnswers.checkRares
local professionSkill, recordRecipes = AskBot.Professions.professionSkill, AskBot.Professions.recordRecipes

--------------------------------------------------------------------------------------------
-- Startup
--------------------------------------------------------------------------------------------

--- Run `fn` as a coroutine, one step per frame; then call onDone(ok, err).
local function runInBackground(fn, onDone)
    local co = coroutine.create(fn)
    local driver = CreateFrame("Frame")
    driver:SetScript("OnUpdate", function(self)
        local ok, err = coroutine.resume(co)
        if not ok or coroutine.status(co) == "dead" then
            self:SetScript("OnUpdate", nil)
            onDone(ok, err)
        end
    end)
end

AskBot.RunInBackground = runInBackground

local function startIndexing()
    D.status = "indexing"
    if _G.AtlasLoot then AskBot.Loot.status = "loading" end
    runInBackground(D.BuildIndex, function(ok, err)
        if not ok then
            D.status = "failed"
            say("Indexing failed: " .. tostring(err))
            return
        end
        D.status = "ready"
        D.progress = 1
        -- A new install: one line, once per account, a few seconds after the index is ready.
        if AskBotDB and not AskBotDB.welcomed then
            AskBotDB.welcomed = true
            C_Timer.After(4, function()
                say("AskBot is ready: click the spyglass by the minimap (or type " .. GOLD .. "/ab|r) to ask, or "
                    .. GOLD .. "/ab <question>|r anywhere. Settings in " .. GOLD .. "/ab options|r. " .. GREY .. "Junk selling at merchants is available but off.|r")
            end)
        end
        if Out.pendingQuestion then
            local q = Out.pendingQuestion
            Out.pendingQuestion = nil
            AskBot.Ask(q)
        end
        -- Optional: AtlasLoot loot tables (they also add gear names to the item index).
        if _G.AtlasLoot then
            runInBackground(AskBot.Loot.Build, function(lootOk, lootErr)
                if not lootOk then
                    AskBot.Loot.status = "absent"
                    say("Couldn't read AtlasLoot's data: " .. tostring(lootErr))
                    if geterrorhandler then geterrorhandler()(lootErr) end
                end
            end)
        end
    end)
end

-- QuestieDB is ready at login. Questie is optional, but when it's running, give it time to
-- finish its staged start-up so its quest checks are used from the first answer.
local function questieLoading()
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    local loaded = isLoaded and isLoaded("Questie")
    return loaded and not (Questie and Questie.started)
end

local function waitForData()
    local waited = 0
    local ticker
    ticker = C_Timer.NewTicker(1, function()
        waited = waited + 1
        local dataReady = _G.LibQuestieDB and _G.NpcDB and _G.QuestDB and _G.ItemDB and _G.ObjectDB
        if not dataReady or (questieLoading() and waited < 90) then
            if not dataReady and waited >= 30 then
                ticker:Cancel()
                D.status = "failed"
                say("QuestieDB isn't loaded, and AskBot needs it. Is it installed and enabled?")
            end
            return
        end
        ticker:Cancel()

        local ok, msg = LibQuestieDB.RequireContract(QUESTIEDB_CONTRACT)
        if not ok then
            D.status = "failed"
            say("This QuestieDB version isn't compatible: " .. tostring(msg))
            return
        end

        local hbd = LibStub and LibStub("HereBeDragons-2.0", true)
        local flags = LibQuestieDB.Enum and LibQuestieDB.Enum.npcFlags
        if not hbd or not flags then
            D.status = "failed"
            say(hbd and "QuestieDB has no NPC flags; it may be too old." or "HereBeDragons isn't loaded, and AskBot needs it. Is it installed and enabled?")
            return
        end
        D.Init(hbd, flags)
        startIndexing()
    end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("TAXIMAP_OPENED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
-- Profession window events differ between clients (classic trade skills and crafts, or the
-- modern C_TradeSkillUI); registering one the client lacks is an error, so try each.
for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_DATA_SOURCE_CHANGED", "CRAFT_SHOW", "CRAFT_UPDATE", "UPDATE_MOUSEOVER_UNIT", "PLAYER_TARGET_CHANGED",
    "UNIT_SPELLCAST_SUCCEEDED", "PLAYER_ENTERING_WORLD", "HEARTHSTONE_BOUND", "TRAINER_SHOW", "TRAINER_UPDATE",
    "LEARNED_SPELL_IN_TAB", "MERCHANT_SHOW", "TRAIT_CONFIG_UPDATED", "CHAT_MSG_SKILL", "NEW_AUCTION_UPDATE" }) do
    local valid = not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event)
    if valid then pcall(events.RegisterEvent, events, event) end
end
-- The AH's own-auctions events: registered whatever IsEventValid says (Forever's legacy AH fires
-- AUCTION_OWNED_LIST_UPDATE, as Auctionator relies on, but AskBot never got it via the check above).
for _, event in ipairs({ "AUCTION_OWNED_LIST_UPDATE", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_CLOSED" }) do
    pcall(events.RegisterEvent, events, event)
end
-- What you sell to a merchant (Sales.lua): its own frame, so nothing else waits on it.
local merchant = CreateFrame("Frame")
for _, event in ipairs({ "MERCHANT_SHOW", "MERCHANT_UPDATE", "MERCHANT_CLOSED", "BAG_UPDATE_DELAYED" }) do pcall(merchant.RegisterEvent, merchant, event) end
merchant:SetScript("OnEvent", function(_, event)
    local ok, err = pcall(AskBot.Sales.OnMerchantEvent, event)
    if not ok and geterrorhandler then geterrorhandler()(err) end
end)
local recordTimer, trainerTimer
local hearthPending

-- Questie has no creature types, so remember which NPCs the game calls beasts as you meet
-- them (account-wide: AskBotDB.creatureTypes[npcId] = 1 beast / 0 not). Skinning uses it.
local beastTypeName
local function learnCreature(unit)
    if not (UnitExists and UnitExists(unit)) or (UnitIsPlayer and UnitIsPlayer(unit)) or not UnitCreatureType then return end
    local guid = UnitGUID and UnitGUID(unit)
    local npcId = guid and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
    if not npcId then return end
    local ctype = UnitCreatureType(unit)
    if not ctype then return end
    if not beastTypeName then
        local info = C_CreatureInfo and C_CreatureInfo.GetCreatureTypeInfo and C_CreatureInfo.GetCreatureTypeInfo(1)
        beastTypeName = info and info.name or "Beast"
    end
    AskBotDB = AskBotDB or {}
    AskBotDB.creatureTypes = AskBotDB.creatureTypes or {}
    AskBotDB.creatureTypes[npcId] = (ctype == beastTypeName or ctype == "Beast") and 1 or 0
end
events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        AskBotCharDB = AskBotCharDB or {}
        AskBotCharDB.knownTaxi = AskBotCharDB.knownTaxi or {}
        waitForData()
        pcall(AskBot.Lockpicking.HookTooltip)
        pcall(AskBot.Sales.Hook)
        pcall(AskBot.Prices.WatchAuctionator)
        C_Timer.After(20, function() pcall(AskBot.Crafts.RecordItemInfo) end)
        C_Timer.After(15, function() pcall(AskBot.DropFormerProfessions) end)
        C_Timer.After(12, function() pcall(AskBot.Sales.LoginTips) end)
    elseif event == "TAXIMAP_OPENED" then
        local ok, learned = pcall(D.RecordTaxiNodes)
        if ok and learned and learned > 0 then
            say("Learned " .. learned .. " flight path" .. (learned == 1 and "" or "s") .. " for route planning.")
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- Hearthstone used: where you arrive is where it goes (a loading screen may come first).
        local unit, _, spellId = ...
        if unit == "player" and AskBot.Crafts.bySpell[spellId] then pcall(AskBot.Sales.OnCraft, spellId) end
        if unit == "player" and spellId == 8690 then
            hearthPending = true
            C_Timer.After(3, function()
                if hearthPending then hearthPending = false; pcall(D.RecordBind) end
            end)
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        if hearthPending then
            C_Timer.After(1, function()
                if hearthPending then hearthPending = false; pcall(D.RecordBind) end
            end)
        end
    elseif event == "HEARTHSTONE_BOUND" then
        -- Set at an inn: you're standing next to it.
        C_Timer.After(0.5, function() pcall(D.RecordBind) end)
    elseif event == "AUCTION_OWNED_LIST_UPDATE" or event == "OWNED_AUCTIONS_UPDATED" then
        AskBot.Sales.ReadOwnedSoon(0.5)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        -- Last chance for this visit (only if the list still holds anything).
        pcall(AskBot.Sales.OnOwnedList, true)
    elseif event == "NEW_AUCTION_UPDATE" then
        pcall(AskBot.Sales.OnSellSlot)
    elseif event == "CHAT_MSG_SKILL" then
        pcall(AskBot.Lockpicking.OnSkillMessage, ...)
    elseif event == "UPDATE_MOUSEOVER_UNIT" or event == "PLAYER_TARGET_CHANGED" then
        pcall(learnCreature, event == "UPDATE_MOUSEOVER_UNIT" and "mouseover" or "target")
    elseif event:find("^TRADE_SKILL") or event:find("^CRAFT") then
        -- The window fires many updates; read it once things settle.
        local kind = event:find("^CRAFT") and "craft" or "trade"
        if recordTimer then recordTimer:Cancel() end
        recordTimer = C_Timer.NewTimer(0.5, function()
            local ok, err = pcall(recordRecipes, kind)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end)
    elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
        if trainerTimer then trainerTimer:Cancel() end
        trainerTimer = C_Timer.NewTimer(0.3, function()
            local ok, err = pcall(AskBot.RecordTraining)
            if not ok and geterrorhandler then geterrorhandler()(err) end
            ok, err = pcall(AskBot.WeaponMasters.Record)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end)
    elseif event == "MERCHANT_SHOW" then
        -- Give Auctionator and the bag data a moment, then sell junk.
        C_Timer.After(0.3, function()
            local ok, err = pcall(AskBot.Prices.RecordMerchant)
            if not ok and geterrorhandler then geterrorhandler()(err) end
            ok, err = pcall(AskBot.Junk.OnMerchant)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end)
    elseif event == "TRAIT_CONFIG_UPDATED" then
        AskBot.Crafts.InvalidateTalents()
    elseif event == "LEARNED_SPELL_IN_TAB" then
        pcall(AskBot.LearnedSpell, (...))
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        -- Let the map settle before asking which zone this is.
        C_Timer.After(3, function()
            local ok, err = pcall(checkRares)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end)
    elseif event == "AUCTION_HOUSE_SHOW" then
        pcall(AskBot.Prices.WatchAuctionator)
        -- A refresh was asked for away from the AH; give Auctionator a moment to set up.
        if AskBotCharDB and AskBotCharDB.refreshPending then
            C_Timer.After(1.5, function() refreshPrices(true) end)
        end
    end
end)

--------------------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------------------

-- /ab help: a short topic list; each topic (a click, or "/ab help gear") lists example questions,
-- clickable unless they need a link or name filled in, or change something.
local HELP_TOPICS = {
    { "levelling", "Levelling", { "what should I do", "where should I level", "levelling plan to 35", "best quests",
        "how much xp to level", "quickest route to Loch Modan", "how long to Stormwind", "what level is Westfall", "dungeons", "rares", "what skills can I learn" } },
    { "quests", "Quests", { "my quests", "hand in route", "which quests should I abandon", "quests here", "kill only quests here",
        "who gives [quest]", "what do I need before [quest]", "what comes after [quest]", "what do I need before Deadmines",
        "quests near [quest]", "what quests take me to Ironforge", "quests for Stormwind rep", "quest starters" } },
    { "items", "Items and places", { "where can I buy Coarse Thread", "where does Linen Cloth drop", "[shift-click an item]",
        "target", "what does VanCleef drop", "what does Defias Pillager drop", "nearest flight master", "nearest mailbox", "where's my class trainer", "what weapon master teaches bows",
        "where is Gryan Stoutmantle" } },
    { "gear", "Gear", { "upgrades", "upgrades legs", "upgrades as tank", "what boss drops are good for me", "is [item] an upgrade",
        "anything in my bags an upgrade" } },
    { "professions", "Professions", { "how do I level tailoring", "tailoring for profit", "what can I craft", "what's low on the AH", "mats for 5 Linen Bag",
        "recipe for Linen Bag", "when can I learn [recipe]", "level blacksmithing vendor", "where can I mine copper", "Peacebloom",
        "where should I mine", "skinning here" } },
    { "farming", "Farming", { "where should I grind", "best farm", "best vendor farm", "farm Linen Cloth", "farm", "farm reset" } },
    { "auction house", "Auction house", { "price of Linen Cloth", "refresh prices", "ah quests", "cost to complete [quest]",
        "my sales", "what should I sell", "what's low on the AH", "sales tips on" } },
    { "hunter/rogue", "Hunters and rogues", { "pet upgrades", "pet upgrades for cat", "where should I level lockpicking",
        "rogue lockpicking quests" } },
    { "group", "Group and friends", { "where is my party", "where is <name>", "who has [quest]",
        "share guild on (friends ask with !ask)" } },
    { "commands", "Commands", { "clear", "again", "history", "missed", "hearth", "show all skinning trainers", "status", "options",
        "version", "hints", "hints on", "forget flights", "forget prices", "debug item [item]" } },
}
-- Examples that change something: shown, never run by a click.
local HELP_NO_CLICK = { clear = true, ["forget flights"] = true, ["forget prices"] = true, ["refresh prices"] = true,
    ["sales tips on"] = true, ["hints on"] = true, ["farm reset"] = true }
AskBot.HELP_TOPICS, AskBot.HELP_NO_CLICK = HELP_TOPICS, HELP_NO_CLICK -- the Ask window (AskPanel.lua) lists them too

local function helpTopic(topic)
    local parts = {}
    for _, ex in ipairs(topic[3]) do
        if ex:find("[%[<(]") or HELP_NO_CLICK[ex] then
            parts[#parts + 1] = GOLD .. ex .. "|r"
        else
            parts[#parts + 1] = makeLink(ex, function() SlashCmdList.ASKBOT(ex) end)
        end
    end
    for i = 1, #parts, 5 do
        say((i == 1 and (GOLD .. topic[2] .. "|r (/ab ...): ") or "  ") .. table.concat(parts, "  ", i, math.min(#parts, i + 4)))
    end
end

local function help(which)
    if which then
        for _, t in ipairs(HELP_TOPICS) do
            if t[1] == which or t[1]:find(which, 1, true) or t[2]:lower():find(which, 1, true) then return helpTopic(t) end
        end
    end
    local links = {}
    for _, t in ipairs(HELP_TOPICS) do links[#links + 1] = makeLink(t[1], function() helpTopic(t) end) end
    say("Ask in plain words: " .. GOLD .. "/ab nearest flight master|r, " .. GOLD .. "/ab who gives <quest>|r, "
        .. GOLD .. "/ab [shift-click anything]|r. Click " .. "|cff71d5ff[pin]|r" .. " on an answer to pin it.")
    say("Topics: " .. table.concat(links, " ") .. GREY .. "  (or /ab help <topic>)|r")
end

--- An installed addon's version (its TOC "## Version"), or nil.
function AskBot.AddOnVersion(addon)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ok, v = pcall(function() return get and get(addon, "Version") end)
    return ok and v or nil
end

--- Is version `a` newer than `b`? Compared per dotted number, so 2.12.0 beats 2.5.1
--- (a string compare says otherwise); missing parts count as 0.
function AskBot.NewerVersion(a, b)
    local pa, pb = {}, {}
    for n in tostring(a):gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in tostring(b):gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

local function status()
    local _, assumed = D.FlightMasters()
    local known = 0
    for _ in pairs(AskBotCharDB and AskBotCharDB.knownTaxi or {}) do known = known + 1 end
    say(string.format("Status: AskBot %s, %s (%d%%). %d services/trainers, %d NPC, %d quest and %d item names.",
        AskBot.AddOnVersion("AskBot") or "(version unknown)", D.status, math.floor(D.progress * 100), D.npcCount, #D.npcNames, #D.questNames, #D.itemNames))
    say(assumed and "Flight paths: none learned yet, so I assume you have them all. Open a flight map to teach me."
        or ("Flight paths: " .. known .. " known."))
    local L = AskBot.Loot
    local loot = L.status == "absent" and "not installed" or L.status == "loading" and "loading..."
        or string.format("%d dungeons/raids, %d bosses", #L.instances, #L.bossNames)
    local watched = #AskBot.Prices.WatchedIds()
    say("AtlasLoot: " .. loot .. ".  Auctionator: " .. (AskBot.Prices.Available()
        and ("yes, " .. watched .. " price" .. (watched == 1 and "" or "s") .. " on your refresh list"
            .. (AskBotCharDB.refreshPending and " (refresh at next AH visit)" or ""))
        or "not installed") .. ".  AHDB: " .. (AskBot.Prices.HasHistory() and "yes, price history" or "not installed") .. ".")
    local C = AskBot.Crafts
    local nCrafts = 0
    for _ in pairs(C.bySpell) do nCrafts = nCrafts + 1 end
    -- The recipes are baked in from ForeverRecipes; say when the installed copy is newer.
    local fr = AskBot.AddOnVersion("ForeverRecipes")
    local behind = C.version and fr and AskBot.NewerVersion(fr, C.version) and ("; you have " .. fr .. ", newer") or ""
    say("Recipes: " .. (C.status == "ready" and (nCrafts .. " (ForeverRecipes " .. tostring(C.version) .. " data" .. behind .. ")")
        or ("none (" .. tostring(C.why) .. ")")) .. ".")
    -- So are the farms' mobs and drops, from forever-db.
    local fdb, baked = AskBot.AddOnVersion("ForeverDB"), AskBot.FarmTables.version
    say("Farms: " .. #AskBot.FarmTables.mobs .. " mobs (forever-db " .. baked .. " data"
        .. (fdb and AskBot.NewerVersion(fdb, baked) and "; you have " .. fdb .. ", newer" or "") .. ").")
    if D.status == "ready" then
        local parts = {}
        for _, t in ipairs(AskBot.targets) do
            parts[#parts + 1] = t.label .. " " .. (D.byTarget[t.id] and #D.byTarget[t.id] or 0)
        end
        say(GREY .. table.concat(parts, ", ") .. "|r")
    end
end


--- /ab debug item <link or ID>: the stats the game reports for an item, and how AskBot scores it.
local function debugItem(text)
    local id = tonumber(text:match("|Hitem:(%d+)") or text:match("^%s*(%d+)%s*$"))
    if not id then return say("Which item? /ab debug item [item link or ID]") end
    local G = AskBot.Gear
    AskBot.Gear.Load({ id }, function()
        local classFile = askerClass()
        local spec = G.Spec(classFile, {})
        local group, req, needs = G.Check(id, classFile, askerLevel(), G.Skills())
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local link = getInfo and select(2, getInfo(id))
        say("Item " .. id .. " " .. itemLinkText(id) .. ": slot " .. tostring(group) .. ", needs level " .. tostring(req)
            .. (needs and (", " .. needs) or ""))
        local parts = {}
        local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
        local ok, stats = pcall(getStats, link)
        for stat, value in pairs(ok and type(stats) == "table" and stats or {}) do
            parts[#parts + 1] = stat .. (G.STAT_KEYS[stat] and "" or "(?)") .. "=" .. tostring(value)
        end
        table.sort(parts)
        say("  stats: " .. (#parts > 0 and table.concat(parts, ", ") or "none reported"))
        if link then
            local merged, fromTooltip = G.Stats(link)
            local extra = {}
            for key in pairs(fromTooltip) do extra[#extra + 1] = key .. "=" .. merged[key] end
            table.sort(extra)
            if #extra > 0 then say("  from Equip: lines: " .. table.concat(extra, ", ")) end
        end
        say("  score for " .. (spec and spec.name or "?") .. ": " .. tostring(spec and link and G.Score(link, spec.weights, group == "ranged")))
    end)
end

--- /ab debug quest <link or name>: what Questie's data holds for a quest's objectives.
local function debugQuest(text)
    local id = tonumber(text:match("|Hquest:(%d+)") or text:match("|Hquestie:(%d+)") or text:match("%((%d+)%)%]")
        or text:match("^%s*(%d+)%s*$"))
    if not id then
        local plain = text:gsub("|H.-|h%[?(.-)%]?|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        plain = plain:gsub("%[%[[^%]]*%]%s*", ""):gsub("[%[%]]", "")
        local hits = D.FindByName(D.questNames, plain)
        id = hits and hits[1][2]
    end
    if not id or not QuestDB.name(id) then return say("Which quest? /ab debug quest [quest link, name or ID]") end

    say("Quest " .. id .. " " .. GOLD .. QuestDB.name(id) .. "|r, level " .. tostring(QuestDB.questLevel(id)))
    local o = QuestDB.objectives(id) or {}
    local function count(list) return list and #list or 0 end
    for _, c in ipairs(o[1] or {}) do
        local p = D.NpcPlace(c[1])
        say("  kill npc " .. c[1] .. " " .. tostring(p and p.name) .. ": " .. (p and #p.spawns or 0) .. " spawns")
    end
    for _, c in ipairs(o[2] or {}) do
        local p = D.ObjectPlace(c[1])
        say("  use object " .. c[1] .. " " .. tostring(p and p.name) .. ": " .. (p and #p.spawns or 0) .. " spawns")
    end
    for _, c in ipairs(o[3] or {}) do
        say("  collect item " .. c[1] .. " " .. itemName(c[1]) .. ": dropped by " .. count(ItemDB.npcDrops(c[1]))
            .. " npcs, " .. count(ItemDB.objectDrops(c[1])) .. " objects, inside " .. count(ItemDB.itemDrops(c[1]))
            .. " items" .. (AskBot.KNOWN.items[c[1]] and ", has a community location" or ""))
    end
    for _, c in ipairs(o[5] or {}) do
        say("  kill credit " .. tostring(c[2]) .. " from " .. count(c[1]) .. " npcs")
    end
    for _, itemId in ipairs(QuestDB.requiredSourceItems and QuestDB.requiredSourceItems(id) or {}) do
        say("  bring item " .. itemId .. " " .. itemName(itemId) .. ": " .. bagCount(itemId) .. " in your bags, dropped by "
            .. count(ItemDB.npcDrops(itemId)) .. " npcs, " .. count(ItemDB.objectDrops(itemId)) .. " objects"
            .. (AskBot.KNOWN.items[itemId] and ", has a community location" or ""))
    end
    local trigger = QuestDB.triggerEnd(id)
    if trigger then say("  explore: " .. tostring(trigger[1]) .. ", " .. #D.ResolveSpawns(trigger[2]) .. " spots") end
    local extras = QuestDB.extraObjectives and QuestDB.extraObjectives(id)
    for _, e in ipairs(type(extras) == "table" and extras or {}) do
        say("  extra: " .. tostring(e[3]) .. ", " .. #D.ResolveSpawns(e[1]) .. " spots")
    end
end

local SHARE_OPTIONS ={ guild = "shareGuild", party = "shareParty", raid = "shareParty", whisper = "shareWhisper",
    whispers = "shareWhisper" }

--- /ab share [guild|party|whisper] [on|off]
local function shareCommand(cmd)
    local where, onoff = cmd:match("^share%s*(%a*)%s*(%a*)$")
    local key = SHARE_OPTIONS[where or ""]
    if key and (onoff == "on" or onoff == "off") then
        AskBot.SetOption(key, onoff == "on")
    elseif where ~= "" and where ~= nil then
        return say("Usage: /ab share guild|party|whisper on|off")
    end
    local function state(k) return AskBot.Option(k) and "|cff66cc33on|r" or "|cffff6060off|r" end
    say("Answering \"!ask <question>\" from others: guild " .. state("shareGuild") .. ", party/raid "
        .. state("shareParty") .. ", whispers " .. state("shareWhisper") .. ".")
    say(GREY .. "  Change with /ab share guild on (or party, whisper; on/off), or in /ab options.|r")
end

local function onSlash(msg, editBox)
    useChatFrameOf(editBox)
    msg = (msg or ""):match("^%s*(.-)%s*$")
    local cmd = msg:lower()
    -- Questions about AskBot itself, handled here so "!ask" is unaffected.
    local meta = cmd:gsub("[%?%.!%s]+$", "")
    if cmd == "" and AskBot.ToggleAskPanel and AskBot.ToggleAskPanel() then
        return
    elseif cmd == "" or meta == "help" or meta == "help me" or meta == "commands" or meta == "what can you do"
        or meta == "what can i ask" then
        help()
    elseif meta:match("^help .+") then
        help(meta:match("^help (.+)$"))
    elseif meta == "version" or meta == "what version" or meta == "askbot version" then
        say("AskBot " .. (AskBot.AddOnVersion("AskBot") or "(version unknown)"))
    elseif cmd == "clear" then
        clearPins()
        say("Pin cleared.")
    elseif cmd == "status" then
        status()
    elseif cmd == "forget flights" then
        AskBotCharDB.knownTaxi = {}
        say("Forgot known flight paths.")
    elseif cmd == "refresh" or cmd == "refresh prices" or cmd == "refresh ah" or cmd == "refresh auction"
        or cmd == "refresh auctions" or cmd == "refresh auction house" then
        refreshPrices(false)
    elseif cmd == "forget prices" then
        AskBotCharDB.priceWatch, AskBotCharDB.refreshPending = {}, nil
        say("Forgot the price list.")
    elseif cmd == "options" or cmd == "settings" or cmd == "config" then
        if not AskBot.OpenOptions() then
            local function onOff(key) return AskBot.Option(key) and "on" or "off" end
            say("Settings: pin best answer " .. onOff("autoPin") .. ", " .. AskBot.Option("maxResults") .. " results per answer, rare alerts "
                .. onOff("rareAlerts") .. ", sales tips at login " .. onOff("salesTips") .. ", record auction history " .. onOff("salesLog") .. ".")
            say("Sell junk at merchants " .. onOff("autoVendor") .. ": greys " .. onOff("junkGrey") .. ", low food " .. onOff("junkFood")
                .. ", gear " .. onOff("junkGear") .. ", keep gear for other specs " .. onOff("junkOffSpec") .. ". Sharing: /ab share")
        end
    elseif cmd == "minimap" or cmd == "minimap on" or cmd == "minimap off" or cmd == "button on" or cmd == "button off" then
        local on = cmd:match("on$") and true or cmd:match("off$") and false or not AskBot.Option("minimapButton")
        AskBot.SetOption("minimapButton", on)
        if AskBot.UpdateMinimapButton then AskBot.UpdateMinimapButton() end
        say("Minimap button " .. (on and "on." or "off. Open the Ask window with /ab."))
    elseif cmd == "hints" or cmd == "hints on" or cmd == "hints off" then
        AskBot.Hints.Command(cmd:match("(%a+)$") ~= "hints" and cmd:match("(%a+)$") or nil)
    elseif cmd:match("^share") then
        shareCommand(cmd)
    elseif cmd == "farm" or cmd == "farm reset" then
        AskBot.Farm.Command(cmd:match("reset$"))
    elseif cmd == "debug farm" then
        AskBot.Farm.Debug()
    elseif cmd == "debug share" then
        local last = AskBot.lastAsk
        say("Last !ask: " .. (last and (tostring(last.sender) .. " (GUID " .. tostring(last.guid) .. ") asked \""
            .. tostring(last.question) .. "\", matched " .. tostring(last.unit or "no group member")) or "none yet"))
        for _, unit in ipairs(groupUnits()) do
            if UnitExists(unit) then
                say("  " .. unit .. ": " .. tostring(UnitName(unit)) .. " (GUID " .. tostring(UnitGUID and UnitGUID(unit)) .. ")")
            end
        end
    elseif cmd == "again" or cmd == "repeat" or cmd == "last" then
        local h = AskBotCharDB and AskBotCharDB.history
        if not h or not h[1] then return say("Nothing to ask again yet.") end
        say(GREY .. "Again: " .. h[1] .. "|r")
        AskBot.Ask(h[1])
    elseif cmd == "history" or cmd == "recent" then
        local h = AskBotCharDB and AskBotCharDB.history or {}
        if not h[1] then return say("No questions yet.") end
        local parts = {}
        for i = 1, math.min(10, #h) do
            local question = h[i]
            parts[#parts + 1] = makeLink(question, function() AskBot.Ask(question) end)
        end
        say("Recent questions: " .. table.concat(parts, " "))
    elseif cmd == "missed" or cmd == "missed clear" then
        AskBot.ShowMissed(cmd == "missed clear")
    elseif cmd:match("^debug skills") then
        say("Skill APIs: GetSkillLineInfo " .. (GetSkillLineInfo and "yes" or "no") .. ", GetProfessions "
            .. (GetProfessions and "yes" or "no") .. ", GetTradeSkillLine " .. (GetTradeSkillLine and "yes" or "no")
            .. ", C_TradeSkillUI " .. (C_TradeSkillUI and "yes" or "no") .. ", GetCraftInfo " .. (GetCraftInfo and "yes" or "no") .. ".")
        local found = {}
        for _, p in ipairs({ "Tailoring", "Leatherworking", "Blacksmithing", "Alchemy", "Enchanting", "Engineering",
            "Cooking", "First Aid", "Mining", "Herbalism", "Skinning", "Fishing" }) do
            local r = professionSkill(p)
            if r ~= false then found[#found + 1] = p .. " " .. tostring(r) end
        end
        say("  Skills seen: " .. (#found > 0 and table.concat(found, ", ") or "none"))
        local rec = {}
        for prof, p in pairs(AskBotCharDB and AskBotCharDB.professions or {}) do
            local n = 0
            for _ in pairs(p.recipes or {}) do n = n + 1 end
            rec[#rec + 1] = prof .. " " .. tostring(p.rank) .. "/" .. tostring(p.max) .. " (" .. n .. " recipes)"
        end
        say("  Recipes read: " .. (#rec > 0 and table.concat(rec, ", ") or "none yet (open a profession window)"))
    elseif cmd:match("^debug item") then
        if D.status ~= "ready" then return say("Still loading, try again in a moment.") end
        debugItem(msg:sub(11))
    elseif cmd:match("^debug quest") then
        if D.status ~= "ready" then return say("Still loading, try again in a moment.") end
        debugQuest(msg:sub(12))
    else
        -- Remember it for /ab again and /ab history (newest first, no repeats).
        AskBotCharDB = AskBotCharDB or {}
        local h = AskBotCharDB.history or {}
        for i = #h, 1, -1 do if h[i]:lower() == msg:lower() then table.remove(h, i) end end
        table.insert(h, 1, msg)
        while #h > 15 do table.remove(h) end
        AskBotCharDB.history = h
        AskBot.Ask(msg)
    end
end

SLASH_ASKBOT1 = "/askbot"
SLASH_ASKBOT2 = "/ab"
SLASH_ASKBOT3 = "/ask"
SlashCmdList.ASKBOT = onSlash
