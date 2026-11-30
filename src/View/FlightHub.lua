local addonName, addonTable = ...

-- Minispiele tragen sich hier selbst ein:
-- { id, title, description, modes = { { id, title }, ... },
--   accent (optional, { r, g, b } für Karte und Buttons), monogram (optional, Buchstabe der Kachel),
--   scoreLabel (Spalte der Bestenliste, Standard "PUNKTE"), secondaryLabel (optionale zweite Spalte),
--   module = { Create(parent), Start(modeId), Pause(), Stop(reason), IsPaused() } }
addonTable.FlightGames = addonTable.FlightGames or {}

addonTable.FlightHubUi = {}
local FlightHubUi = addonTable.FlightHubUi

local FRAME_WIDTH = 372
local MINIMIZED_WIDTH = 250
local TITLE_HEIGHT = 30
local BODY_HEIGHT = 466
local CARD_WIDTH = FRAME_WIDTH - 32
local ENTRY_HEIGHT = 88
local ENTRY_SPACING = 8
local MENU_LIST_TOP = 78
local MENU_LIST_BOTTOM = 14
local MENU_SCROLL_STEP = 48
local MODE_BUTTON_WIDTH = 102
local LEADERBOARD_BUTTON_WIDTH = 96
local LEADERBOARD_ROWS = 15
local LEADERBOARD_ROW_HEIGHT = 20
local TILE_SIZE = 32
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local CLICK_SOUND = SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "
local ACCENT = { 0.25, 0.58, 1 }
local LIDL_RED = { 1, 0.15, 0.15 }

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

-- ---------------------------------------------------------------------------
-- Gestaltungs-Helfer
-- ---------------------------------------------------------------------------

local function Scale(color, factor)
    return { color[1] * factor, color[2] * factor, color[3] * factor }
end

local function Lighten(color, amount)
    return {
        color[1] + (1 - color[1]) * amount,
        color[2] + (1 - color[2]) * amount,
        color[3] + (1 - color[3]) * amount,
    }
end

-- HORIZONTAL: from = links, to = rechts. VERTICAL: from = unten, to = oben.
local function ApplyGradient(texture, orientation, from, fromAlpha, to, toAlpha)
    texture:SetColorTexture(1, 1, 1, 1)
    texture:SetGradient(orientation,
        CreateColor(from[1], from[2], from[3], fromAlpha),
        CreateColor(to[1], to[2], to[3], toAlpha))
end

-- 1-Pixel-Rahmen aus vier Texturen; gibt eine Funktion zum Umfärben zurück.
local function CreateBorder(owner)
    local edges = {}
    local function Edge(pointA, pointB, horizontal)
        local edge = owner:CreateTexture(nil, "BORDER")
        edge:SetPoint(pointA)
        edge:SetPoint(pointB)
        if horizontal then
            edge:SetHeight(1)
        else
            edge:SetWidth(1)
        end
        table.insert(edges, edge)
    end
    Edge("TOPLEFT", "TOPRIGHT", true)
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", true)
    Edge("TOPLEFT", "BOTTOMLEFT", false)
    Edge("TOPRIGHT", "BOTTOMRIGHT", false)

    return function(red, green, blue, alpha)
        for _, edge in ipairs(edges) do
            edge:SetColorTexture(red, green, blue, alpha)
        end
    end
end

local function AddShine(owner, strength)
    local shine = owner:CreateTexture(nil, "ARTWORK")
    shine:SetPoint("TOPLEFT", owner, "TOPLEFT", 1, -1)
    shine:SetPoint("TOPRIGHT", owner, "TOPRIGHT", -1, -1)
    shine:SetHeight(math.max(1, owner:GetHeight() / 2))
    ApplyGradient(shine, "VERTICAL", { 1, 1, 1 }, 0, { 1, 1, 1 }, strength)
    return shine
end

-- Flache Buttons: "solid" für Hauptaktionen, "ghost" für Nebenaktionen.
-- Ein deaktivierter Button gilt als ausgewählt (z. B. der aktive Reiter der Bestenliste).
local function UpdateFlatButton(button)
    local red, green, blue = button.accent[1], button.accent[2], button.accent[3]
    local selected = not button:IsEnabled()
    local hovered = button.hovered and not selected

    if selected then
        button.background:SetColorTexture(red * 0.3, green * 0.3, blue * 0.3, 0.95)
        button.setBorder(red * 0.8, green * 0.8, blue * 0.8, 0.8)
        button.label:SetTextColor(1, 1, 1)
    elseif button.style == "ghost" then
        if hovered then
            button.background:SetColorTexture(1, 1, 1, 0.07)
            button.setBorder(1, 1, 1, 0.28)
            button.label:SetTextColor(0.95, 0.96, 1)
        else
            button.background:SetColorTexture(1, 1, 1, 0.03)
            button.setBorder(1, 1, 1, 0.12)
            button.label:SetTextColor(0.7, 0.74, 0.82)
        end
    elseif hovered then
        button.background:SetColorTexture(red * 0.32, green * 0.32, blue * 0.32, 0.95)
        button.setBorder(red * 0.75, green * 0.75, blue * 0.75, 0.75)
        button.label:SetTextColor(1, 1, 1)
    else
        button.background:SetColorTexture(red * 0.18, green * 0.18, blue * 0.18, 0.95)
        button.setBorder(red * 0.55, green * 0.55, blue * 0.55, 0.55)
        button.label:SetTextColor(0.88, 0.9, 0.95)
    end
end

local function CreateFlatButton(parent, width, height, style, accent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height)
    button.style = style or "solid"
    button.accent = accent or ACCENT

    button.background = button:CreateTexture(nil, "BACKGROUND")
    button.background:SetAllPoints()
    button.setBorder = CreateBorder(button)
    AddShine(button, button.style == "solid" and 0.05 or 0.03)

    button.label = button:CreateFontString(nil, "OVERLAY")
    button.label:SetFont(FONT, 11, "")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.label:SetShadowOffset(1, -1)
    button.label:SetShadowColor(0, 0, 0, 0.7)
    button:SetFontString(button.label)

    button:SetScript("OnEnter", function(self)
        self.hovered = true
        UpdateFlatButton(self)
    end)
    button:SetScript("OnLeave", function(self)
        self.hovered = false
        self.label:SetPoint("CENTER", self, "CENTER", 0, 0)
        UpdateFlatButton(self)
    end)
    button:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then
            self.label:SetPoint("CENTER", self, "CENTER", 1, -1)
        end
    end)
    button:SetScript("OnMouseUp", function(self)
        self.label:SetPoint("CENTER", self, "CENTER", 0, 0)
    end)
    button:SetScript("OnEnable", UpdateFlatButton)
    button:SetScript("OnDisable", UpdateFlatButton)

    UpdateFlatButton(button)
    return button
end

local function SetButtonAccent(button, accent)
    button.accent = accent or ACCENT
    UpdateFlatButton(button)
end

local function FirstLetter(text)
    return text:match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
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
            SetButtonAccent(tab, leaderboardGame.accent)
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
        local tab = CreateFlatButton(leaderboardPanel, MODE_BUTTON_WIDTH, 22, "ghost")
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
    header:SetSize(CARD_WIDTH, 16)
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

    local headerLine = header:CreateTexture(nil, "ARTWORK")
    headerLine:SetHeight(1)
    headerLine:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
    headerLine:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
    ApplyGradient(headerLine, "HORIZONTAL", ACCENT, 0.6, ACCENT, 0.05)

    for index = 1, LEADERBOARD_ROWS do
        local row = CreateFrame("Frame", nil, leaderboardPanel)
        row:SetSize(CARD_WIDTH, LEADERBOARD_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", leaderboardPanel, "TOPLEFT", 16, -110 - (index - 1) * LEADERBOARD_ROW_HEIGHT)

        local stripe = row:CreateTexture(nil, "BACKGROUND")
        stripe:SetAllPoints()
        stripe:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0.0)

        row.highlight = row:CreateTexture(nil, "BORDER")
        row.highlight:SetAllPoints()
        ApplyGradient(row.highlight, "HORIZONTAL", { 1, 0.82, 0.2 }, 0.2, { 1, 0.82, 0.2 }, 0.04)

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

    local refreshButton = CreateFlatButton(leaderboardPanel, 130, 22, "solid")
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
            local record = entry.records[index]
            if best > 0 then
                record:SetText("Rekord: " .. FormatNumber(best))
                record:SetTextColor(1, 0.82, 0.2)
            else
                record:SetText("Noch kein Rekord")
                record:SetTextColor(0.48, 0.52, 0.6)
            end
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
    local accent = game.accent or ACCENT

    local card = CreateFrame("Frame", nil, list)
    card:SetSize(CARD_WIDTH, ENTRY_HEIGHT)
    card:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * (ENTRY_HEIGHT + ENTRY_SPACING))
    card:EnableMouse(true)

    local background = card:CreateTexture(nil, "BACKGROUND", nil, -8)
    background:SetAllPoints()
    background:SetColorTexture(0.05, 0.058, 0.085, 0.95)

    local glow = card:CreateTexture(nil, "BACKGROUND", nil, -7)
    glow:SetAllPoints()
    ApplyGradient(glow, "HORIZONTAL", accent, 1, accent, 0)

    local setBorder = CreateBorder(card)

    local bar = card:CreateTexture(nil, "ARTWORK")
    bar:SetWidth(2)
    bar:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    bar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    bar:SetColorTexture(accent[1] * 0.8, accent[2] * 0.8, accent[3] * 0.8, 0.9)

    -- Spielsymbol: Kachel mit Anfangsbuchstaben, neben Titel und Beschreibung.
    local tile = CreateFrame("Frame", nil, card)
    tile:SetSize(TILE_SIZE, TILE_SIZE)
    tile:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -10)
    local tileBackground = tile:CreateTexture(nil, "BACKGROUND")
    tileBackground:SetAllPoints()
    ApplyGradient(tileBackground, "VERTICAL", Scale(accent, 0.18), 1, Scale(accent, 0.38), 1)
    CreateBorder(tile)(accent[1] * 0.7, accent[2] * 0.7, accent[3] * 0.7, 0.7)
    local letter = CreateText(tile, 16)
    letter:SetPoint("CENTER", tile, "CENTER", 1, 0)
    letter:SetTextColor(Lighten(accent, 0.55)[1], Lighten(accent, 0.55)[2], Lighten(accent, 0.55)[3])
    letter:SetText(game.monogram or FirstLetter(game.title))

    local title = CreateText(card, 14)
    title:SetPoint("TOPLEFT", tile, "TOPRIGHT", 10, -1)
    title:SetText(game.title)

    local description = CreateText(card, 11)
    description:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    description:SetWidth(CARD_WIDTH - TILE_SIZE - 38)
    description:SetJustifyH("LEFT")
    description:SetWordWrap(false)
    description:SetTextColor(0.62, 0.66, 0.74)
    description:SetText(game.description)

    local entry = { game = game, records = {} }

    -- Hover ohne OnUpdate: Karte und ihre Buttons prüfen beim Betreten/Verlassen, ob die Maus noch drauf ist.
    local function UpdateHover()
        local hovered = card:IsMouseOver()
        if hovered == entry.hovered then
            return
        end
        entry.hovered = hovered
        glow:SetAlpha(hovered and 0.12 or 0.05)
        if hovered then
            setBorder(accent[1], accent[2], accent[3], 0.35)
        else
            setBorder(1, 1, 1, 0.07)
        end
    end
    card:SetScript("OnEnter", UpdateHover)
    card:SetScript("OnLeave", UpdateHover)

    local function AddButton(button)
        button:HookScript("OnEnter", UpdateHover)
        button:HookScript("OnLeave", UpdateHover)
        return button
    end

    for modeIndex, mode in ipairs(game.modes) do
        local button = AddButton(CreateFlatButton(card, MODE_BUTTON_WIDTH, 22, "solid", accent))
        button:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 14 + (modeIndex - 1) * (MODE_BUTTON_WIDTH + 6), 18)
        button:SetText(mode.title)
        button:SetScript("OnClick", function()
            PlaySound(CLICK_SOUND)
            StartGame(game, mode.id)
        end)

        local record = CreateText(card, 10)
        record:SetPoint("TOP", button, "BOTTOM", 0, -3)
        entry.records[modeIndex] = record
    end

    local leaderboardButton = AddButton(CreateFlatButton(card, LEADERBOARD_BUTTON_WIDTH, 22, "ghost"))
    leaderboardButton:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -12, 18)
    leaderboardButton:SetText("Bestenliste")
    leaderboardButton:SetScript("OnClick", function()
        PlaySound(CLICK_SOUND)
        ShowLeaderboard(game)
    end)

    entry.hovered = true
    card:SetScript("OnShow", UpdateHover)
    UpdateHover()
    table.insert(menuEntries, entry)
end

local function CreateMenu()
    menuPanel = CreateFrame("Frame", nil, body)
    menuPanel:SetAllPoints()

    local games = addonTable.FlightGames

    -- Kopfbereich
    local eyebrow = CreateText(menuPanel, 9)
    eyebrow:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 18, -14)
    eyebrow:SetTextColor(0.45, 0.6, 0.85)
    eyebrow:SetText("BORDUNTERHALTUNG")

    local heading = CreateText(menuPanel, 19)
    heading:SetPoint("TOPLEFT", eyebrow, "BOTTOMLEFT", 0, -4)
    heading:SetText("Langer Flug?")

    local subheading = CreateText(menuPanel, 11)
    subheading:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -4)
    subheading:SetTextColor(0.62, 0.66, 0.74)
    subheading:SetText("Vertreib dir die Zeit mit einem Minispiel.")

    local separator = menuPanel:CreateTexture(nil, "ARTWORK")
    separator:SetHeight(1)
    separator:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 16, -(MENU_LIST_TOP - 9))
    separator:SetPoint("TOPRIGHT", menuPanel, "TOPRIGHT", -16, -(MENU_LIST_TOP - 9))
    ApplyGradient(separator, "HORIZONTAL", ACCENT, 0.35, ACCENT, 0)

    -- Die Spieleliste scrollt mit dem Mausrad, sobald sie nicht mehr ins Fenster passt.
    local viewport = CreateFrame("Frame", nil, menuPanel)
    viewport:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 16, -MENU_LIST_TOP)
    viewport:SetPoint("BOTTOMRIGHT", menuPanel, "BOTTOMRIGHT", -16, MENU_LIST_BOTTOM)
    if viewport.SetClipsChildren then
        viewport:SetClipsChildren(true)
    end

    local list = CreateFrame("Frame", nil, viewport)
    list:SetSize(CARD_WIDTH, 1)
    list:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, 0)

    for index, game in ipairs(games) do
        CreateMenuEntry(game, index, list)
    end

    local viewportHeight = BODY_HEIGHT - MENU_LIST_TOP - MENU_LIST_BOTTOM
    local contentHeight = #games * ENTRY_HEIGHT + math.max(0, #games - 1) * ENTRY_SPACING
    local maxScroll = math.max(0, contentHeight - viewportHeight)
    local scroll = 0

    local thumb
    if maxScroll > 0 then
        local track = menuPanel:CreateTexture(nil, "ARTWORK")
        track:SetWidth(2)
        track:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 9, 0)
        track:SetPoint("BOTTOMRIGHT", viewport, "BOTTOMRIGHT", 9, 0)
        track:SetColorTexture(1, 1, 1, 0.06)

        thumb = menuPanel:CreateTexture(nil, "OVERLAY")
        thumb:SetWidth(2)
        thumb:SetHeight(viewportHeight * viewportHeight / contentHeight)
        thumb:SetColorTexture(ACCENT[1] * 0.8, ACCENT[2] * 0.8, ACCENT[3] * 0.8, 0.7)
    end

    local function ApplyScroll()
        list:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, scroll)
        if thumb then
            local travel = viewportHeight - thumb:GetHeight()
            thumb:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 9, -travel * scroll / maxScroll)
        end
    end

    viewport:EnableMouseWheel(true)
    viewport:SetScript("OnMouseWheel", function(_, delta)
        scroll = math.max(0, math.min(maxScroll, scroll - delta * MENU_SCROLL_STEP))
        ApplyScroll()
    end)
    ApplyScroll()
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
    frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    frame:SetBackdropColor(0.022, 0.026, 0.045, 0.96)
    frame:SetBackdropBorderColor(0.18, 0.42, 0.78, 0.95)
    RestorePosition()

    -- Leichter Farbverlauf von oben, damit das Fenster nicht flach wirkt.
    local ambient = frame:CreateTexture(nil, "BACKGROUND", nil, 7)
    ambient:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    ambient:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
    ambient:SetHeight(220)
    ApplyGradient(ambient, "VERTICAL", { 0.04, 0.07, 0.14 }, 0, { 0.05, 0.1, 0.2 }, 0.5)

    local titleBar = CreateFrame("Frame", nil, frame)
    titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
    titleBar:SetHeight(TITLE_HEIGHT - 1)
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
    ApplyGradient(titleBackground, "HORIZONTAL", { 0.05, 0.18, 0.38 }, 0.95, { 0.03, 0.05, 0.1 }, 0.95)

    local titleLine = titleBar:CreateTexture(nil, "ARTWORK")
    titleLine:SetHeight(1)
    titleLine:SetPoint("BOTTOMLEFT", titleBar, "BOTTOMLEFT", 0, 0)
    titleLine:SetPoint("BOTTOMRIGHT", titleBar, "BOTTOMRIGHT", 0, 0)
    ApplyGradient(titleLine, "HORIZONTAL", { 0.25, 0.5, 0.85 }, 0.7, LIDL_RED, 0.25)

    local logo = CreateFrame("Frame", nil, titleBar)
    logo:SetSize(18, 18)
    logo:SetPoint("LEFT", titleBar, "LEFT", 7, 0)
    local logoBackground = logo:CreateTexture(nil, "BACKGROUND")
    logoBackground:SetAllPoints()
    ApplyGradient(logoBackground, "VERTICAL", { 0.06, 0.2, 0.45 }, 1, { 0.15, 0.4, 0.75 }, 1)
    CreateBorder(logo)(0.45, 0.65, 0.95, 0.7)
    local logoDot = logo:CreateTexture(nil, "OVERLAY")
    logoDot:SetSize(4, 4)
    logoDot:SetPoint("TOPRIGHT", logo, "TOPRIGHT", -2, -2)
    logoDot:SetColorTexture(LIDL_RED[1], LIDL_RED[2], LIDL_RED[3], 1)
    local logoLetter = CreateText(logo, 12)
    logoLetter:SetPoint("CENTER", logo, "CENTER", 0, 0)
    logoLetter:SetText("L")

    minimizeButton = CreateFlatButton(titleBar, 22, 18, "ghost")
    minimizeButton:SetPoint("RIGHT", titleBar, "RIGHT", -6, 0)
    minimizeButton:SetScript("OnClick", function()
        FlightHubUi.SetMinimized(not IsMinimized())
    end)

    menuButton = CreateFlatButton(titleBar, 56, 18, "ghost")
    menuButton:SetPoint("RIGHT", minimizeButton, "LEFT", -4, 0)
    menuButton:SetText("Menü")
    menuButton:SetScript("OnClick", function()
        StopActiveGame("menu")
        ShowView("menu")
    end)

    titleText = CreateText(titleBar, 12)
    titleText:SetPoint("LEFT", logo, "RIGHT", 7, 0)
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
