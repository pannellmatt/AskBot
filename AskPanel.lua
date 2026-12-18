-- AskPanel.lua
-- The Ask window (bare /ab, the minimap button, or the Addon Compartment): a question box plus
-- clickable examples by topic, so nobody has to remember what to type. Answers still go to chat.
-- Topics and examples are AskBot.HELP_TOPICS (AskBot.lua), so /ab help and the window agree.

local _, AskBot = ...

local GOLD, GREY = "|cffffd100", "|cff9d9d9d"
local panel, box, hint, topicButtons, exampleButtons, current
local MAX_EXAMPLES = 14

--- Run a question as if typed after /ab (so history, help and commands all work).
local function run(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" then return end
    SlashCmdList.ASKBOT(text)
end

--- An example with a part to fill in ("who gives [quest]"): put it in the box with that part
--- selected, so typing or shift-clicking a link replaces it.
local function fillIn(text)
    box:SetText(text)
    box:SetFocus()
    local s, e = text:find("[%[<][^%]>]*[%]>]")
    if s then box:HighlightText(s - 1, e) else box:SetCursorPosition(#text) end
end

local function examplesFor(topic)
    if topic == "recent" then
        local h = AskBotCharDB and AskBotCharDB.history or {}
        local list = {}
        for i = 1, math.min(MAX_EXAMPLES, #h) do list[i] = h[i] end
        return list, "Your recent questions"
    end
    for _, t in ipairs(AskBot.HELP_TOPICS) do
        if t[1] == topic then return t[3], t[2] end
    end
    return {}, ""
end

--- Does this example need something filled in, or change a setting? Then it goes in the box.
function AskBot.AskPanelNeedsInput(text)
    return text:find("[%[<]") ~= nil or (AskBot.HELP_NO_CLICK and AskBot.HELP_NO_CLICK[text]) or false
end

local function showTopic(topic)
    current = topic
    local list, title = examplesFor(topic)
    panel.topicTitle:SetText(GOLD .. title .. "|r")
    for i, b in ipairs(exampleButtons) do
        local text = list[i]
        if text then
            b.question = text
            b.label:SetText((AskBot.AskPanelNeedsInput(text) and GREY or "|cffffffff") .. text .. "|r")
            b:Show()
        else
            b:Hide()
        end
    end
    panel.empty:SetShown(#list == 0)
    for _, tb in ipairs(topicButtons) do
        if tb.topic == topic then tb:LockHighlight() else tb:UnlockHighlight() end
    end
end

local function updateHint()
    hint:SetShown(box:GetText() == "" and not box:HasFocus())
end

local function build()
    panel = CreateFrame("Frame", "AskBotAskFrame", UIParent, "BasicFrameTemplateWithInset")
    panel:SetSize(500, 400)
    panel:SetPoint("CENTER", 0, 60)
    panel:SetFrameStrata("DIALOG")
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:SetClampedToScreen(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:Hide()
    tinsert(UISpecialFrames, "AskBotAskFrame") -- Escape closes it

    local title = panel.TitleText or panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    if not panel.TitleText then title:SetPoint("TOP", 0, -5) end
    title:SetText("AskBot")

    -- The question box.
    box = CreateFrame("EditBox", "AskBotAskBox", panel, "InputBoxTemplate")
    box:SetSize(390, 24)
    box:SetPoint("TOPLEFT", 22, -34)
    box:SetAutoFocus(false)
    box:SetMaxLetters(255)
    box:SetScript("OnEnterPressed", function(self)
        local text = self:GetText()
        self:SetText("")
        self:ClearFocus()
        run(text)
        if current == "recent" then showTopic("recent") end
    end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEditFocusGained", updateHint)
    box:SetScript("OnEditFocusLost", updateHint)
    box:SetScript("OnTextChanged", updateHint)
    hint = box:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    hint:SetPoint("LEFT", 2, 0)
    hint:SetText("Ask anything: nearest flight master, who gives <quest>...")

    local ask = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    ask:SetSize(60, 22)
    ask:SetPoint("LEFT", box, "RIGHT", 6, 0)
    ask:SetText("Ask")
    ask:SetScript("OnClick", function() box:GetScript("OnEnterPressed")(box) end)

    -- Topics down the left.
    topicButtons = {}
    local topics = { { "recent", "Recent" } }
    for _, t in ipairs(AskBot.HELP_TOPICS) do topics[#topics + 1] = { t[1], t[2] } end
    for i, t in ipairs(topics) do
        local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        b:SetSize(140, 24)
        b:SetPoint("TOPLEFT", 16, -66 - (i - 1) * 27)
        b:SetText(t[2])
        b.topic = t[1]
        b:SetScript("OnClick", function() showTopic(t[1]) end)
        topicButtons[i] = b
    end

    -- Examples on the right: a click asks it, or puts it in the box to finish.
    panel.topicTitle = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.topicTitle:SetPoint("TOPLEFT", 172, -70)
    exampleButtons = {}
    for i = 1, MAX_EXAMPLES do
        local b = CreateFrame("Button", nil, panel)
        b:SetSize(310, 19)
        b:SetPoint("TOPLEFT", 172, -88 - (i - 1) * 20)
        b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        b.label:SetPoint("LEFT", 4, 0)
        b.label:SetJustifyH("LEFT")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b:SetScript("OnClick", function(self)
            if AskBot.AskPanelNeedsInput(self.question) then
                fillIn(self.question)
            else
                run(self.question)
                if current == "recent" then showTopic("recent") end
            end
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.question, 1, 1, 1)
            GameTooltip:AddLine(AskBot.AskPanelNeedsInput(self.question)
                and "Click to put it in the box, then fill in the highlighted part (type, or shift-click a link)."
                or "Click to ask. The answer appears in chat.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        exampleButtons[i] = b
    end
    panel.empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    panel.empty:SetPoint("TOPLEFT", 176, -92)
    panel.empty:SetText("Nothing asked yet.")

    local foot = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    foot:SetPoint("BOTTOMLEFT", 18, 14)
    foot:SetText("Answers appear in chat. You can also type /ab <question> anywhere.")
    local opts = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    opts:SetSize(80, 22)
    opts:SetPoint("BOTTOMRIGHT", -14, 10)
    opts:SetText("Options")
    opts:SetScript("OnClick", function() run("options") end)
    updateHint()
end

--- Shift-clicking an item, quest or spell while the box has focus puts its link in the box.
local function hookLinks()
    if not hooksecurefunc or not ChatEdit_InsertLink then return end
    hooksecurefunc("ChatEdit_InsertLink", function(link)
        if box and link and box:HasFocus() then box:Insert(link) end
    end)
end

--- Open (or close) the Ask window. False if it can't be built on this client.
function AskBot.ToggleAskPanel()
    if not panel then
        local ok, err = pcall(build)
        if not ok then
            panel = nil
            if geterrorhandler then geterrorhandler()("AskBot Ask window: " .. tostring(err)) end
            return false
        end
    end
    if panel:IsShown() then
        panel:Hide()
    else
        panel:Show()
        showTopic(current or ((AskBotCharDB and AskBotCharDB.history and AskBotCharDB.history[1]) and "recent" or "levelling"))
    end
    return true
end

-- Addon Compartment (the addons button by the minimap, where the client has one); see the toc.
function AskBot_OnAddonCompartmentClick(_, button)
    if button == "RightButton" then run("options") else AskBot.ToggleAskPanel() end
end

--------------------------------------------------------------------------------------------
-- Minimap button: drag it round the minimap edge; the angle is saved in AskBotDB.minimapAngle.
--------------------------------------------------------------------------------------------
local mapButton

local function placeMapButton()
    local angle = math.rad(AskBotDB and AskBotDB.minimapAngle or 200)
    local r = (Minimap:GetWidth() / 2) + 5
    mapButton:ClearAllPoints()
    mapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function buildMapButton()
    local b = CreateFrame("Button", "AskBotMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local icon = b:CreateTexture(nil, "BACKGROUND")
    icon:SetTexture("Interface\\Icons\\INV_Misc_Spyglass_03")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", 0, 1)
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    b:SetScript("OnClick", function(_, button)
        if button == "RightButton" then run("options") else AskBot.ToggleAskPanel() end
    end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            AskBotDB.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            placeMapButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("AskBot")
        GameTooltip:AddLine("Click: ask a question", 1, 1, 1)
        GameTooltip:AddLine("Right-click: options", 1, 1, 1)
        GameTooltip:AddLine("Drag: move this button", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    mapButton = b
end

--- Show or hide the minimap button to match the minimapButton option.
function AskBot.UpdateMinimapButton()
    if not Minimap then return end
    local want = AskBot.Option("minimapButton")
    if want and not mapButton then
        local ok, err = pcall(buildMapButton)
        if not ok then
            mapButton = nil
            if geterrorhandler then geterrorhandler()("AskBot minimap button: " .. tostring(err)) end
            return
        end
    end
    if mapButton then
        mapButton:SetShown(want and true or false)
        if want then placeMapButton() end
    end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(_, event)
    if event ~= "PLAYER_LOGIN" then return end
    AskBot.UpdateMinimapButton()
    hookLinks()
end)
