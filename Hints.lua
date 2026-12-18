-- Hints.lua
-- One-line chat hints at the right moment, each its own option (off unless switched on):
--   hintLevelUp:  on level up, the best zone to quest in now, with links to the full answers.
--   hintTidy:     on entering a zone, when quests in your log have gone grey: a link to tidy up.
--   hintSkinning: when your Skinning lets you skin a higher level: a link to "skinning here".
-- /ab hints on|off switches all three.

local _, AskBot = ...
local D = AskBot.Data
local Out = AskBot.Out
local say, makeLink, GOLD, GREY = Out.say, Out.makeLink, Out.GOLD, Out.GREY
local Hints = {}
AskBot.Hints = Hints

Hints.KEYS = { "hintLevelUp", "hintTidy", "hintSkinning" }

local function ask(question)
    return makeLink(question, function() SlashCmdList.ASKBOT(question) end)
end

--- "Level 24: best zone now Redridge Mountains. [where should I level] [what should I do]"
function Hints.LevelUp(level)
    if not AskBot.Option("hintLevelUp") or D.status ~= "ready" then return end
    local L = AskBot.Levelling
    local list = L.rankZones and L.rankZones(level, L.doableQuests(level))
    local best = list and list[1]
    say("Level " .. level .. (best and (": best zone now " .. GOLD .. D.ZoneName(best.map) .. "|r.") or ".") .. " "
        .. ask("where should I level") .. " " .. ask("what should I do"))
end

-- Grey quests: say once per count (again only when more have gone grey).
local greyShown = 0

--- "3 quests in your log are grey (little XP): [which quests should I abandon]"
function Hints.Tidy()
    if not AskBot.Option("hintTidy") or D.status ~= "ready" then return end
    local L = AskBot.Levelling
    local n = 0
    for _, q in ipairs(AskBot.Quests.questLogEntries()) do
        if L.questIsGrey(QuestDB.questLevel(q.id)) then n = n + 1 end
    end
    if n <= greyShown then
        greyShown = math.min(greyShown, n) -- dropped some: a later rise is news again
        return
    end
    greyShown = n
    say(n .. " quest" .. (n == 1 and " in your log is" or "s in your log are") .. " grey (little XP): "
        .. ask("which quests should I abandon"))
end

--- "Skinning 105: you can skin level 21 beasts now. [skinning here] [how do I level skinning]"
--- Only when the level you can skin goes up; the first reading on a character is just stored.
function Hints.Skinning(rank)
    if not rank or not AskBot.SkinLevelFor then return end
    AskBotCharDB = AskBotCharDB or {}
    local top = AskBot.SkinLevelFor(rank)
    local before = AskBotCharDB.skinTop
    AskBotCharDB.skinTop = math.max(before or 0, top) -- kept up to date even while the hint is off
    if AskBot.Option("hintSkinning") and before and top > before then
        say("Skinning " .. rank .. ": you can skin level " .. top .. " beasts now. " .. ask("skinning here") .. " "
            .. ask("how do I level skinning"))
    end
end

--- /ab hints [on|off]: all three at once; without on/off, says how they stand.
function Hints.Command(onoff)
    if onoff == "on" or onoff == "off" then
        for _, k in ipairs(Hints.KEYS) do AskBot.SetOption(k, onoff == "on") end
    end
    local function state(k) return AskBot.Option(k) and "|cff66cc33on|r" or "|cffff6060off|r" end
    say("Hints: best zone on level up " .. state("hintLevelUp") .. ", grey quests " .. state("hintTidy")
        .. ", skinning range " .. state("hintSkinning") .. "." .. GREY .. " /ab hints on|off, or one by one in /ab options.|r")
end

local function safely(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and geterrorhandler then geterrorhandler()("AskBot hint: " .. tostring(err)) end
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LEVEL_UP", "ZONE_CHANGED_NEW_AREA", "CHAT_MSG_SKILL", "PLAYER_LOGIN" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_LEVEL_UP" then
        -- After the level-up fanfare (and UnitLevel catching up); arg1 is the new level.
        local level = tonumber(arg1)
        if level then C_Timer.After(3, function() safely(Hints.LevelUp, level) end) end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        C_Timer.After(6, function() safely(Hints.Tidy) end) -- after the rare alerts (3 s)
    elseif event == "CHAT_MSG_SKILL" then
        local rank = type(arg1) == "string" and not (issecretvalue and issecretvalue(arg1))
            and tonumber(arg1:match("Skinning has increased to (%d+)"))
        if rank then safely(Hints.Skinning, rank) end
    elseif event == "PLAYER_LOGIN" then
        -- Store this character's skinning range, so the first rise after login is news.
        C_Timer.After(5, function()
            local rank = AskBot.ProfessionSkill and AskBot.ProfessionSkill("Skinning")
            if type(rank) == "number" and AskBot.SkinLevelFor then
                AskBotCharDB = AskBotCharDB or {}
                AskBotCharDB.skinTop = math.max(AskBotCharDB.skinTop or 0, AskBot.SkinLevelFor(rank))
            end
        end)
    end
end)
