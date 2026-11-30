local addonName, addonTable = ...

-- Minispiele tragen sich hier selbst ein:
-- { id, title, description, modes = { { id, title }, ... },
--   scoreLabel (Spalte der Bestenliste, Standard "PUNKTE"), secondaryLabel (optionale zweite Spalte),
--   module = { Create(parent), Start(modeId), Pause(), Stop(reason), IsPaused() } }
addonTable.FlightGames = addonTable.FlightGames or {}

addonTable.FlightHubUi = {}
local FlightHubUi = addonTable.FlightHubUi

local FRAME_WIDTH = 372
local MINIMIZED_WIDTH = 250
local TITLE_HEIGHT = 30
local BODY_HEIGHT = 466
local ENTRY_HEIGHT = 84
local ENTRY_SPACING = 6
local MENU_LIST_TOP = 54
local MENU_LIST_BOTTOM = 28
local MENU_SCROLL_STEP = 45
local MODE_BUTTON_WIDTH = 102
local LEADERBOARD_ROWS = 15
local LEADERBOARD_ROW_HEIGHT = 20
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local CLICK_SOUND = SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

local frame
local titleText
local minimizeButton
local menuButton
local body
local menuPanel
local gameContainer
local menuEntries = {}
local activeGame
local view = "menu"             -- menu | game | leaderboard
local testMode = false

local leaderboardPanel
local leaderboardHeading
local leaderboardSubheading
local leaderboardEmptyText
local leaderboardScoreHeader
local leaderboardSecondaryHeader
local leaderboardTabs = {}
local leaderboardRows = {}
local leaderboardGame
local leaderboardModeId

local function GetHubSettings()
    if type(LidlRouletteDB.flightHub) ~= "table" then
        LidlRouletteDB.flightHub = {}
    end
    return LidlRouletteDB.flightHub
end

local function IsMinimized()
    return GetHubSettings().minimized == true
end

local function CreateText(parent, size)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, "")
    text:SetTextColor(1, 1, 1)
    return text
end

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

-- Oben links verankert, damit das Fenster beim Minimieren nach oben zusammenklappt.
local function SavePosition()
    local left, top = frame:GetLeft(), frame:GetTop()
    if not left or not top then
        return
    end

    local settings = GetHubSettings()
    settings.left = left
    settings.top = top
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

local function RestorePosition()
    local settings = GetHubSettings()
    frame:ClearAllPoints()
    if settings.left and settings.top then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", settings.left, settings.top)
    else
        frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -140, -160)
    end
end

local function UpdateTitle()
    local text = "|cff2674ccL|cffff0000i|rDL Flugspiele"
    if view == "game" and activeGame then
        text = text .. " |cff8899aa-|r " .. activeGame.game.title
        if IsMinimized() and activeGame.game.module.IsPaused() then
            text = text .. " |cffffd100(Pause)|r"
        end
    elseif view == "leaderboard" then
        text = text .. " |cff8899aa-|r Bestenliste"
    end
    titleText:SetText(text)
end

local function ApplyLayout()
    local minimized = IsMinimized()
    body:SetShown(not minimized)
    frame:SetSize(minimized and MINIMIZED_WIDTH or FRAME_WIDTH, minimized and TITLE_HEIGHT or TITLE_HEIGHT + BODY_HEIGHT)
    minimizeButton:SetText(minimized and "+" or "-")
    menuButton:SetShown(view ~= "menu" and not minimized)
    UpdateTitle()
end

local function GetModeTitle(game, modeId)
    for _, mode in ipairs(game.modes) do
        if mode.id == modeId then
            return mode.title
        end
    end
    return modeId
end

-- ---------------------------------------------------------------------------
-- Bestenliste
-- ---------------------------------------------------------------------------

local function RefreshLeaderboard()
    if not leaderboardGame then
        return
    end

    local guildName = addonTable.Leaderboard.GetGuildName()
    leaderboardHeading:SetText(leaderboardGame.title .. " |cff8899aa-|r " .. GetModeTitle(leaderboardGame, leaderboardModeId))
    leaderboardSubheading:SetText(guildName and ("Gilde: " .. guildName) or "Keine Gilde - nur deine eigenen Rekorde")
    leaderboardScoreHeader:SetText(leaderboardGame.scoreLabel or "PUNKTE")
    leaderboardSecondaryHeader:SetText(leaderboardGame.secondaryLabel or "")

    for index, tab in ipairs(leaderboardTabs) do
        local mode = leaderboardGame.modes[index]
        tab:SetShown(mode ~= nil)
        if mode then
            tab:SetText(mode.title)
            tab:SetEnabled(mode.id ~= leaderboardModeId)
        end
    end

    local entries = addonTable.Leaderboard.GetEntries(leaderboardGame.id, leaderboardModeId)

    -- Ist man selbst nicht in den Top 15, ersetzt die eigene Platzierung die letzte Zeile.
    local shown = {}
    local ownRank
    for rank, entry in ipairs(entries) do
        if entry.isMe then
            ownRank = rank
        end
        if rank <= LEADERBOARD_ROWS then
            shown[rank] = { rank = rank, entry = entry }
        end
    end
    if ownRank and ownRank > LEADERBOARD_ROWS then
        shown[LEADERBOARD_ROWS] = { rank = ownRank, entry = entries[ownRank] }
    end

    for index, row in ipairs(leaderboardRows) do
        local item = shown[index]
        row:SetShown(item ~= nil)
        if item then
            local entry = item.entry
            row.rank:SetText(item.rank .. ".")
            row.name:SetText(entry.name)
            row.lines:SetText(tostring(entry.lines))
            row.lines:SetShown(leaderboardGame.secondaryLabel ~= nil)
            row.score:SetText(FormatNumber(entry.score))
            local red, green, blue = 1, 1, 1
            if entry.isMe then
                red, green, blue = 1, 0.82, 0.2
            elseif item.rank == 1 then
                red, green, blue = 0.45, 0.85, 1
            end
            row.name:SetTextColor(red, green, blue)
            row.score:SetTextColor(red, green, blue)
            row.highlight:SetShown(entry.isMe)
        end
    end
    leaderboardEmptyText:SetShown(#entries == 0)
end

local function CreateLeaderboard()
    leaderboardPanel = CreateFrame("Frame", nil, body)
    leaderboardPanel:SetAllPoints()
    leaderboardPanel:Hide()

    leaderboardHeading = CreateText(leaderboardPanel, 16)
    leaderboardHeading:SetPoint("TOP", leaderboardPanel, "TOP", 0, -14)

    leaderboardSubheading = CreateText(leaderboardPanel, 11)
    leaderboardSubheading:SetPoint("TOP", leaderboardHeading, "BOTTOM", 0, -6)
    leaderboardSubheading:SetTextColor(0.75, 0.78, 0.85)

    for index = 1, 3 do
        local tab = CreateFrame("Button", nil, leaderboardPanel, "UIPanelButtonTemplate")
        tab:SetSize(MODE_BUTTON_WIDTH, 22)
        tab:SetPoint("TOPLEFT", leaderboardPanel, "TOPLEFT", 16 + (index - 1) * (MODE_BUTTON_WIDTH + 6), -58)
        tab:SetScript("OnClick", function()
            leaderboardModeId = leaderboardGame.modes[index].id
            PlaySound(CLICK_SOUND)
            RefreshLeaderboard()
        end)
        leaderboardTabs[index] = tab
    end

    local function Column(parent, size, anchor, x, justify)
        local text = CreateText(parent, size)
        text:SetPoint(anchor, parent, anchor, x, 0)
        text:SetJustifyH(justify)
        return text
    end

    local header = CreateFrame("Frame", nil, leaderboardPanel)
    header:SetSize(FRAME_WIDTH - 32, 16)
    header:SetPoint("TOPLEFT", leaderboardPanel, "TOPLEFT", 16, -92)
    local headers = {}
    for index, column in ipairs({ { "#", "LEFT", 4, "LEFT" }, { "NAME", "LEFT", 34, "LEFT" },
        { "", "RIGHT", -96, "RIGHT" }, { "", "RIGHT", -6, "RIGHT" } }) do
        local text = Column(header, 10, column[2], column[3], column[4])
        text:SetTextColor(0.55, 0.62, 0.75)
        text:SetText(column[1])
        headers[index] = text
    end
    leaderboardSecondaryHeader = headers[3]
    leaderboardScoreHeader = headers[4]

    for index = 1, LEADERBOARD_ROWS do
        local row = CreateFrame("Frame", nil, leaderboardPanel)
        row:SetSize(FRAME_WIDTH - 32, LEADERBOARD_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", leaderboardPanel, "TOPLEFT", 16, -110 - (index - 1) * LEADERBOARD_ROW_HEIGHT)

        local stripe = row:CreateTexture(nil, "BACKGROUND")
        stripe:SetAllPoints()
        stripe:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0.0)

        row.highlight = row:CreateTexture(nil, "BORDER")
        row.highlight:SetAllPoints()
        row.highlight:SetColorTexture(1, 0.82, 0.2, 0.12)

        row.rank = Column(row, 11, "LEFT", 4, "LEFT")
        row.rank:SetTextColor(0.7, 0.72, 0.78)
        row.name = Column(row, 12, "LEFT", 34, "LEFT")
        row.name:SetWidth(170)
        row.name:SetWordWrap(false)
        row.lines = Column(row, 11, "RIGHT", -96, "RIGHT")
        row.lines:SetTextColor(0.7, 0.72, 0.78)
        row.score = Column(row, 12, "RIGHT", -6, "RIGHT")
        leaderboardRows[index] = row
    end

    leaderboardEmptyText = CreateText(leaderboardPanel, 12)
    leaderboardEmptyText:SetPoint("TOP", leaderboardPanel, "TOP", 0, -150)
    leaderboardEmptyText:SetTextColor(0.6, 0.64, 0.72)
    leaderboardEmptyText:SetText("Noch keine Einträge. Spiel eine Runde!")

    local refreshButton = CreateFrame("Button", nil, leaderboardPanel, "UIPanelButtonTemplate")
    refreshButton:SetSize(130, 22)
    refreshButton:SetPoint("BOTTOM", leaderboardPanel, "BOTTOM", 0, 14)
    refreshButton:SetText("Aktualisieren")
    refreshButton:SetScript("OnClick", function()
        PlaySound(CLICK_SOUND)
        if not addonTable.Leaderboard.GetGuildName() then
            print(PREFIX .. "Du bist in keiner Gilde.")
        elseif addonTable.Leaderboard.RequestSync() then
            print(PREFIX .. "Bestenliste wird bei deiner Gilde angefragt ...")
        else
            print(PREFIX .. "Die Bestenliste wurde gerade erst aktualisiert.")
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Ansichten
-- ---------------------------------------------------------------------------

local function RefreshMenu()
    for _, entry in ipairs(menuEntries) do
        for index, mode in ipairs(entry.game.modes) do
            local best = addonTable.Leaderboard.GetPersonalBest(entry.game.id, mode.id)
            entry.records[index]:SetText(best > 0 and ("Rekord: " .. FormatNumber(best)) or "Noch kein Rekord")
        end
    end
end

local function ShowView(newView)
    view = newView
    menuPanel:SetShown(view == "menu")
    gameContainer:SetShown(view == "game")
    leaderboardPanel:SetShown(view == "leaderboard")
    if view == "menu" then
        RefreshMenu()
    elseif view == "leaderboard" then
        RefreshLeaderboard()
    end
    ApplyLayout()
end

local function StopActiveGame(reason)
    if not activeGame then
        return
    end

    local game = activeGame.game
    activeGame = nil
    game.module.Stop(reason)
    if game.root then
        game.root:Hide()
    end
end

local function StartGame(game, modeId)
    StopActiveGame("switch")
    if not game.root then
        game.root = game.module.Create(gameContainer)
    end

    game.root:Show()
    activeGame = { game = game, modeId = modeId }
    ShowView("game")
    game.module.Start(modeId)
end

local function ShowLeaderboard(game, modeId)
    leaderboardGame = game
    leaderboardModeId = modeId or game.modes[1].id
    ShowView("leaderboard")
end

local function CreateMenuEntry(game, index, list)
    local entry = CreateFrame("Frame", nil, list, "BackdropTemplate")
    entry:SetSize(FRAME_WIDTH - 32, ENTRY_HEIGHT)
    entry:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * (ENTRY_HEIGHT + ENTRY_SPACING))
    entry:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    entry:SetBackdropColor(0.08, 0.1, 0.16, 0.92)
    entry:SetBackdropBorderColor(0.15, 0.45, 0.8, 0.8)

    local title = CreateText(entry, 15)
    title:SetPoint("TOPLEFT", entry, "TOPLEFT", 12, -8)
    title:SetText(game.title)

    local description = CreateText(entry, 11)
    description:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    description:SetWidth(FRAME_WIDTH - 56)
    description:SetJustifyH("LEFT")
    description:SetWordWrap(false)
    description:SetTextColor(0.75, 0.78, 0.85)
    description:SetText(game.description)

    local records = {}
    for modeIndex, mode in ipairs(game.modes) do
        local button = CreateFrame("Button", nil, entry, "UIPanelButtonTemplate")
        button:SetSize(MODE_BUTTON_WIDTH, 22)
        button:SetPoint("BOTTOMLEFT", entry, "BOTTOMLEFT", 10 + (modeIndex - 1) * (MODE_BUTTON_WIDTH + 6), 18)
        button:SetText(mode.title)
        button:SetScript("OnClick", function()
            PlaySound(CLICK_SOUND)
            StartGame(game, mode.id)
        end)

        local record = CreateText(entry, 10)
        record:SetPoint("TOP", button, "BOTTOM", 0, -3)
        record:SetTextColor(1, 0.82, 0.2)
        records[modeIndex] = record
    end

    local leaderboardButton = CreateFrame("Button", nil, entry, "UIPanelButtonTemplate")
    leaderboardButton:SetSize(MODE_BUTTON_WIDTH, 22)
    leaderboardButton:SetPoint("BOTTOMRIGHT", entry, "BOTTOMRIGHT", -10, 18)
    leaderboardButton:SetText("Bestenliste")
    leaderboardButton:SetScript("OnClick", function()
        PlaySound(CLICK_SOUND)
        ShowLeaderboard(game)
    end)

    table.insert(menuEntries, { game = game, records = records })
end

local function CreateMenu()
    menuPanel = CreateFrame("Frame", nil, body)
    menuPanel:SetAllPoints()

    local heading = CreateText(menuPanel, 16)
    heading:SetPoint("TOP", menuPanel, "TOP", 0, -16)
    heading:SetText("Langer Flug?")

    local subheading = CreateText(menuPanel, 11)
    subheading:SetPoint("TOP", heading, "BOTTOM", 0, -6)
    subheading:SetTextColor(0.75, 0.78, 0.85)
    subheading:SetText("Vertreib dir die Zeit mit einem Minispiel.")

    -- Die Spieleliste scrollt mit dem Mausrad, sobald sie nicht mehr ins Fenster passt.
    local viewport = CreateFrame("Frame", nil, menuPanel)
    viewport:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 16, -MENU_LIST_TOP)
    viewport:SetPoint("BOTTOMRIGHT", menuPanel, "BOTTOMRIGHT", -16, MENU_LIST_BOTTOM)
    if viewport.SetClipsChildren then
        viewport:SetClipsChildren(true)
    end

    local list = CreateFrame("Frame", nil, viewport)
    list:SetSize(FRAME_WIDTH - 32, 1)
    list:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, 0)

    local games = addonTable.FlightGames
    for index, game in ipairs(games) do
        CreateMenuEntry(game, index, list)
    end

    local viewportHeight = BODY_HEIGHT - MENU_LIST_TOP - MENU_LIST_BOTTOM
    local contentHeight = #games * ENTRY_HEIGHT + math.max(0, #games - 1) * ENTRY_SPACING
    local maxScroll = math.max(0, contentHeight - viewportHeight)
    local scroll = 0

    local track, thumb
    if maxScroll > 0 then
        track = menuPanel:CreateTexture(nil, "ARTWORK")
        track:SetWidth(3)
        track:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 10, 0)
        track:SetPoint("BOTTOMRIGHT", viewport, "BOTTOMRIGHT", 10, 0)
        track:SetColorTexture(1, 1, 1, 0.1)

        thumb = menuPanel:CreateTexture(nil, "OVERLAY")
        thumb:SetWidth(3)
        thumb:SetHeight(viewportHeight * viewportHeight / contentHeight)
        thumb:SetColorTexture(0.3, 0.6, 1, 0.8)
    end

    local function ApplyScroll()
        list:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, scroll)
        if thumb then
            local travel = viewportHeight - thumb:GetHeight()
            thumb:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 10, -travel * scroll / maxScroll)
        end
    end

    viewport:EnableMouseWheel(true)
    viewport:SetScript("OnMouseWheel", function(_, delta)
        scroll = math.max(0, math.min(maxScroll, scroll - delta * MENU_SCROLL_STEP))
        ApplyScroll()
    end)
    ApplyScroll()

    local footer = CreateText(menuPanel, 10)
    footer:SetPoint("BOTTOM", menuPanel, "BOTTOM", 0, 10)
    footer:SetWidth(FRAME_WIDTH - 32)
    footer:SetTextColor(0.55, 0.58, 0.65)
    footer:SetText("Bei der Landung wird ein laufendes Spiel beendet.")
end

local function Initialize()
    if frame then
        return
    end

    frame = CreateFrame("Frame", "LidlRouletteFlightHubFrame", UIParent, "BackdropTemplate")
    frame:SetFrameStrata("HIGH")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    local scale = math.min(1, (UIParent:GetHeight() - 40) / (TITLE_HEIGHT + BODY_HEIGHT))
    frame:SetScale(math.max(0.5, scale))
    frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 2 })
    frame:SetBackdropColor(0.03, 0.035, 0.06, 0.94)
    frame:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)
    RestorePosition()

    local titleBar = CreateFrame("Frame", nil, frame)
    titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    titleBar:SetHeight(TITLE_HEIGHT)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    titleBar:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    local titleBackground = titleBar:CreateTexture(nil, "BACKGROUND")
    titleBackground:SetAllPoints()
    titleBackground:SetColorTexture(0.0, 0.2, 0.42, 0.95)

    minimizeButton = CreateFrame("Button", nil, titleBar, "UIPanelButtonTemplate")
    minimizeButton:SetSize(24, 20)
    minimizeButton:SetPoint("RIGHT", titleBar, "RIGHT", -6, 0)
    minimizeButton:SetScript("OnClick", function()
        FlightHubUi.SetMinimized(not IsMinimized())
    end)

    menuButton = CreateFrame("Button", nil, titleBar, "UIPanelButtonTemplate")
    menuButton:SetSize(56, 20)
    menuButton:SetPoint("RIGHT", minimizeButton, "LEFT", -4, 0)
    menuButton:SetText("Menü")
    menuButton:SetScript("OnClick", function()
        StopActiveGame("menu")
        ShowView("menu")
    end)

    titleText = CreateText(titleBar, 12)
    titleText:SetPoint("LEFT", titleBar, "LEFT", 10, 0)
    titleText:SetPoint("RIGHT", minimizeButton, "LEFT", -6, 0)
    titleText:SetJustifyH("LEFT")
    titleText:SetWordWrap(false)

    body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -TITLE_HEIGHT)
    body:SetSize(FRAME_WIDTH, BODY_HEIGHT)

    gameContainer = CreateFrame("Frame", nil, body)
    gameContainer:SetAllPoints()
    gameContainer:Hide()

    CreateMenu()
    CreateLeaderboard()

    addonTable.Leaderboard.RegisterListener(function()
        if not frame:IsShown() then
            return
        end
        if view == "leaderboard" then
            RefreshLeaderboard()
        elseif view == "menu" then
            RefreshMenu()
        end
    end)

    frame:Hide()
end

-- ---------------------------------------------------------------------------
-- Schnittstelle
-- ---------------------------------------------------------------------------

function FlightHubUi.SetMinimized(minimized)
    GetHubSettings().minimized = minimized and true or false
    if not frame then
        return
    end
    if minimized and activeGame then
        activeGame.game.module.Pause()
    end
    ApplyLayout()
end

function FlightHubUi.Open(isTest)
    Initialize()
    testMode = isTest and true or false
    if frame:IsShown() then
        return
    end

    ShowView("menu")
    frame:Show()
    PlaySound(CLICK_SOUND)
end

function FlightHubUi.Close(reason)
    if not frame then
        return
    end
    StopActiveGame(reason)
    testMode = false
    frame:Hide()
end

function FlightHubUi.IsShown()
    return frame ~= nil and frame:IsShown()
end

function FlightHubUi.OnFlightStarted()
    if not LidlRouletteDB.settings.areFlightGamesEnabled then
        return
    end
    if FlightHubUi.IsShown() then
        -- Ein Testfenster wird ab jetzt wie ein echtes Flugfenster behandelt.
        testMode = false
        return
    end
    FlightHubUi.Open(false)
end

function FlightHubUi.OnFlightEnded()
    if testMode then
        return
    end
    if activeGame then
        -- Ein laufendes Spiel wird beim Landen nicht abgebrochen. Das Fenster bleibt offen
        -- und verhält sich ab jetzt wie ein Testfenster, das der Spieler selbst schließt.
        testMode = true
        return
    end
    FlightHubUi.Close("flightEnded")
end

-- Wird von den Einstellungen aufgerufen, wenn die Flugspiele an- oder abgeschaltet werden.
function FlightHubUi.OnSettingChanged()
    if LidlRouletteDB.settings.areFlightGamesEnabled then
        if addonTable.Flight.IsOnTaxi() then
            FlightHubUi.Open(false)
        end
    elseif not testMode then
        FlightHubUi.Close("disabled")
    end
end

-- /lidl flug: Im Flug holt es das Fenster nach vorne, am Boden öffnet/schließt es ein Testfenster.
function FlightHubUi.ToggleTest()
    if addonTable.Flight.IsOnTaxi() then
        FlightHubUi.Open(false)
        FlightHubUi.SetMinimized(false)
        return
    end

    if FlightHubUi.IsShown() then
        if GetHubSettings().minimized then
            FlightHubUi.SetMinimized(false)
            return
        end
        FlightHubUi.Close("closed")
    else
        FlightHubUi.Open(true)
    end
end
