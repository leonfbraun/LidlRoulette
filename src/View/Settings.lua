local addonName, addonTable = ...

addonTable.SettingsUi = {}
local SettingsUi = addonTable.SettingsUi

SettingsUi.panel = CreateFrame("Frame", "LidlRouletteSettingsPanel", UIParent)
SettingsUi.panel.name = "Lidl Roulette"
SettingsUi.panel.checkboxes = {}

local function CreatePanelHeading()
    local title = SettingsUi.panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(SettingsUi.panel.name)

    local description = SettingsUi.panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    description:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    description:SetText("Aktiviere/ deaktiviere das Challenge Roulette")
end

local function CreateEnableRouletteCheckbox()
    local checkbox = CreateFrame("CheckButton", nil, SettingsUi.panel, "UICheckButtonTemplate")
    checkbox:SetPoint("TOPLEFT", SettingsUi.panel, "TOPLEFT", 16, -80)
    checkbox:SetChecked(LidlRouletteDB.settings.isRouletteEnabled)

    local label = checkbox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", checkbox, "RIGHT", 4, 0)
    label:SetText("Roulette aktiviert")

    checkbox:SetScript("OnClick", function(self)
        local isChecked = self:GetChecked()
        LidlRouletteDB.settings.isRouletteEnabled = isChecked
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Roulette " .. (isChecked and "aktiviert" or "deaktiviert"))
    end)

    table.insert(SettingsUi.panel.checkboxes, checkbox)
    SettingsUi.enableRouletteCheckbox = checkbox
end

local function CreateEnableClankerChallengesCheckbox()
    local checkbox = CreateFrame("CheckButton", nil, SettingsUi.panel, "UICheckButtonTemplate")
    checkbox:SetPoint("TOPLEFT", SettingsUi.panel, "TOPLEFT", 16, -116)
    checkbox:SetChecked(LidlRouletteDB.settings.areClankerChallengesEnabled)

    local label = checkbox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", checkbox, "RIGHT", 4, 0)
    label:SetText("Clanker-Challenges erlauben")

    checkbox:SetScript("OnClick", function(self)
        local isChecked = self:GetChecked()
        LidlRouletteDB.settings.areClankerChallengesEnabled = isChecked
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Clanker-Challenges " .. (isChecked and "aktiviert" or "deaktiviert"))
    end)

    table.insert(SettingsUi.panel.checkboxes, checkbox)
    SettingsUi.enableClankerChallengesCheckbox = checkbox
end

local function CreateEnableMusicChallengesCheckbox()
    local checkbox = CreateFrame("CheckButton", nil, SettingsUi.panel, "UICheckButtonTemplate")
    checkbox:SetPoint("TOPLEFT", SettingsUi.panel, "TOPLEFT", 16, -152)
    checkbox:SetChecked(LidlRouletteDB.settings.areMusicChallengesEnabled)

    local label = checkbox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", checkbox, "RIGHT", 4, 0)
    label:SetText("Musik-Challenges erlauben")

    checkbox:SetScript("OnClick", function(self)
        local isChecked = self:GetChecked()
        LidlRouletteDB.settings.areMusicChallengesEnabled = isChecked
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Musik-Challenges " .. (isChecked and "aktiviert" or "deaktiviert"))
    end)

    table.insert(SettingsUi.panel.checkboxes, checkbox)
    SettingsUi.enableMusicChallengesCheckbox = checkbox
end

local function CreateEnableFlightGamesCheckbox()
    local checkbox = CreateFrame("CheckButton", nil, SettingsUi.panel, "UICheckButtonTemplate")
    checkbox:SetPoint("TOPLEFT", SettingsUi.panel, "TOPLEFT", 16, -188)
    checkbox:SetChecked(LidlRouletteDB.settings.areFlightGamesEnabled)

    local label = checkbox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", checkbox, "RIGHT", 4, 0)
    label:SetText("Minispiele beim Fliegen anbieten")

    checkbox:SetScript("OnClick", function(self)
        local isChecked = self:GetChecked()
        LidlRouletteDB.settings.areFlightGamesEnabled = isChecked
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Kaufland Flugspiele " .. (isChecked and "aktiviert" or "deaktiviert"))
        addonTable.FlightHubUi.OnSettingChanged()
    end)

    table.insert(SettingsUi.panel.checkboxes, checkbox)
    SettingsUi.enableFlightGamesCheckbox = checkbox
end

CreatePanelHeading()
CreateEnableRouletteCheckbox()
CreateEnableClankerChallengesCheckbox()
CreateEnableMusicChallengesCheckbox()
CreateEnableFlightGamesCheckbox()

SettingsUi.panel:SetScript("OnShow", function()
    SettingsUi.enableRouletteCheckbox:SetChecked(LidlRouletteDB.settings.isRouletteEnabled)
    SettingsUi.enableClankerChallengesCheckbox:SetChecked(LidlRouletteDB.settings.areClankerChallengesEnabled)
    SettingsUi.enableMusicChallengesCheckbox:SetChecked(LidlRouletteDB.settings.areMusicChallengesEnabled)
    SettingsUi.enableFlightGamesCheckbox:SetChecked(LidlRouletteDB.settings.areFlightGamesEnabled)
end)

local settingsCategory
local function OpenSettings()
    if settingsCategory and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(settingsCategory:GetID())
        return
    end

    local openLegacySettings = _G.InterfaceOptionsFrame_OpenToCategory
    if openLegacySettings then
        openLegacySettings(SettingsUi.panel)
        openLegacySettings(SettingsUi.panel)
    end
end

local registrationFrame = CreateFrame("Frame")
registrationFrame:RegisterEvent("ADDON_LOADED")
registrationFrame:SetScript("OnEvent", function(self, _, loadedAddonName)
    if loadedAddonName ~= addonName then
        return
    end

    local interfaceOptionsAddCategory = _G.InterfaceOptions_AddCategory

    if Settings and Settings.RegisterCanvasLayoutCategory then
        settingsCategory = Settings.RegisterCanvasLayoutCategory(SettingsUi.panel, SettingsUi.panel.name)
        Settings.RegisterAddOnCategory(settingsCategory)
    elseif interfaceOptionsAddCategory then
        interfaceOptionsAddCategory(SettingsUi.panel)
    else
        error("No supported interface options registration API found")
    end

    local compartment = _G.AddonCompartmentFrame
    if compartment and compartment.RegisterAddon then
        compartment:RegisterAddon({
            text = SettingsUi.panel.name,
            func = OpenSettings,
        })
    end

    self:UnregisterEvent("ADDON_LOADED")
end)
