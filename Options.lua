-- Options.lua
-- Account-wide settings (AskBotDB) and their panel in the game's Settings > AddOns.

local _, AskBot = ...

local DEFAULTS = {
    autoPin = true,       -- pin the best answer automatically
    maxResults = 3,       -- places listed for "nearest" questions
    shareGuild = false,   -- answer "!ask" questions in guild chat
    shareParty = false,   -- ... in party and raid chat
    shareWhisper = false, -- ... in whispers
    rareAlerts = true,    -- say when a zone you enter has a rare that drops an upgrade
    salesTips = false,    -- "Worth selling today" at login (off for new installs; see LoadOptions)
    autoVendor = false,   -- sell junk at merchants (unless the AH pays clearly more); off for new installs
    junkGrey = true,      -- ...grey items
    junkFood = true,      -- ...food and drink 10+ levels below you
    junkGear = false,     -- ...gear you can't use or have outgrown (on for those who had auto-sell before)
    junkOffSpec = true,   -- ...but keep gear that's an upgrade for any of your class's specs
    salesLog = true,      -- record your auction house history (Sales.lua)
    farmLog = true,       -- time your kills and count their loot (Farming.lua)
    minimapButton = true, -- the spyglass button by the minimap that opens the Ask window (AskPanel.lua)
    tooltipLines = true,  -- item tooltips: upgrade or not, and where it comes from (Tooltip.lua)
    hintLevelUp = false,  -- hints (Hints.lua): best zone on level up
    hintTidy = false,     -- ...grey quests in your log, on entering a zone
    hintSkinning = false, -- ...when your Skinning reaches a higher beast level
}
AskBot.DEFAULTS = DEFAULTS

function AskBot.Option(key)
    local v = AskBotDB and AskBotDB[key]
    if v == nil then return DEFAULTS[key] end
    return v
end

function AskBot.SetOption(key, value)
    AskBotDB = AskBotDB or {}
    AskBotDB[key] = value
end

local category, layout

local function registerPanel()
    if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting) then return end
    category, layout = Settings.RegisterVerticalLayoutCategory("AskBot")

    local function checkbox(key, name, tooltip)
        local setting = Settings.RegisterAddOnSetting(category, "ASKBOT_" .. key, key, AskBotDB,
            Settings.VarType.Boolean, name, DEFAULTS[key])
        Settings.CreateCheckbox(category, setting, tooltip)
    end
    -- Section headers, where this client has them.
    local function header(text)
        pcall(function()
            if layout and CreateSettingsListSectionHeaderInitializer then
                layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
            end
        end)
    end

    header("Answers")
    checkbox("autoPin", "Pin the best answer",
        "Put a waypoint on the best answer automatically. You can always click [pin] on any answer.")

    local results = Settings.RegisterAddOnSetting(category, "ASKBOT_maxResults", "maxResults", AskBotDB,
        Settings.VarType.Number, "Results per answer", DEFAULTS.maxResults)
    local sliderOptions = Settings.CreateSliderOptions(1, 5, 1)
    if MinimalSliderWithSteppersMixin then
        sliderOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right)
    end
    Settings.CreateSlider(category, results, sliderOptions,
        "How many places to list for questions like 'nearest skinning trainer'.")

    do
        local setting = Settings.RegisterAddOnSetting(category, "ASKBOT_minimapButton", "minimapButton", AskBotDB,
            Settings.VarType.Boolean, "Minimap button", DEFAULTS.minimapButton)
        Settings.CreateCheckbox(category, setting, "Show the spyglass button by the minimap that opens the Ask window. "
            .. "Without it, /ab opens the window.")
        pcall(function()
            setting:SetValueChangedCallback(function() if AskBot.UpdateMinimapButton then AskBot.UpdateMinimapButton() end end)
        end)
    end

    checkbox("tooltipLines", "Item tooltip lines",
        "Add to item tooltips whether it's an upgrade for you, and where it drops or who sells it when there are only a few places.")

    header("Alerts")
    checkbox("rareAlerts", "Rare alerts",
        "When you enter a zone, say if a rare mob near your level there can drop an upgrade for you.")
    checkbox("salesTips", "Sales tips at login",
        "Shortly after login, list items you've sold before that are priced well above usual today, and crafts with a wide margin.")

    header("Junk selling")
    checkbox("autoVendor", "Sell junk at merchants",
        "When you open a merchant, sell the kinds of junk ticked below, 12 at a time (the buyback size), unless the "
        .. "auction house pays at least 1.5x the vendor price and 1s more; click [sell] in chat for more.")
    checkbox("junkGrey", "Grey items", "Sell grey (poor quality) items.")
    checkbox("junkFood", "Food and drink 10+ levels below you", "Sell food and drink whose level is 10 or more below yours.")
    checkbox("junkGear", "Gear you can't use or have outgrown",
        "Sell weapons and armour your class can't use, or 5+ levels below you and no upgrade. Gear with a Use: effect or no stats is always kept.")
    checkbox("junkOffSpec", "Keep gear for other specs",
        "When selling gear, keep anything that's an upgrade for any of your class's specs (a two-hander while you tank).")

    header("Hints")
    checkbox("hintLevelUp", "Best zone on level up",
        "When you level up, say which zone is best to quest in now, with links to the full answers.")
    checkbox("hintTidy", "Grey quests in your log",
        "When you enter a zone and quests in your log have gone grey (little XP), say so with a link to tidy up.")
    checkbox("hintSkinning", "Skinning range",
        "When your Skinning lets you skin higher-level beasts, say so with a link to 'skinning here'.")

    header("Auction history")
    checkbox("salesLog", "Record auction history",
        "Record what you post, sell, buy and craft (all characters), for /ab sales and the sales tips. Off: nothing new is recorded.")

    header("Farming")
    checkbox("farmLog", "Time my kills",
        "While you're solo in the open world, record how long kills take and what they drop, for /ab farm and the planner's Farm pages. Off: nothing new is recorded.")

    header("Sharing")
    checkbox("shareGuild", "Answer !ask in guild chat",
        "When a guild member types '!ask <question>' in guild chat, AskBot answers there for them.")
    checkbox("shareParty", "Answer !ask in party and raid chat",
        "When someone in your group types '!ask <question>', AskBot answers in party or raid chat.")
    checkbox("shareWhisper", "Answer !ask in whispers",
        "When someone whispers you '!ask <question>', AskBot whispers the answer back.")

    Settings.RegisterAddOnCategory(category)
end

--- Open the settings panel; false if this client has no Settings panel API.
function AskBot.OpenOptions()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
        return true
    end
    return false
end

--- Settings at login: carry older saves forward, then fill in missing defaults. Existing users keep
--- what they had: the defaults loop writes every key, so anyone who has run AskBot before has
--- autoVendor saved.
function AskBot.LoadOptions()
    AskBotDB = AskBotDB or {}
    local db = AskBotDB
    local existing = next(db) ~= nil
    -- Saved before these settings existed (junkGrey came with them): only then do the migrations
    -- below stand for "this user had the old behaviour". A new install's second login has
    -- autoVendor saved too, from the defaults, and must still get the first-sale line.
    local legacy = existing and db.junkGrey == nil
    -- Gear selling became its own setting (off for new installs): on for those who had auto-sell.
    if legacy and db.autoVendor ~= nil and db.junkGear == nil then db.junkGear = true end
    -- Login sales tips: was AskBotDB.sales.tipsOff, now an option (off for new installs).
    if db.salesTips == nil and type(db.sales) == "table" then
        db.salesTips = not db.sales.tipsOff
        db.sales.tipsOff = nil
    end
    -- The welcome and first-sale lines are for new installs only.
    if existing then
        if db.welcomed == nil then db.welcomed = true end
        if legacy and db.autoVendor ~= nil and db.soldOnce == nil then db.soldOnce = true end
    end
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(_, event)
    if event ~= "PLAYER_LOGIN" then return end
    AskBot.LoadOptions()
    local ok, err = pcall(registerPanel)
    if not ok then
        category = nil
        if geterrorhandler then geterrorhandler()("AskBot settings panel: " .. tostring(err)) end
    end
end)
