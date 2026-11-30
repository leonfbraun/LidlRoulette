local addonName, addonTable = ...

-- Minispiele tragen sich hier selbst ein:
-- { id, title, description, modes = { { id, title }, ... },
--   accent (optional, { r, g, b } für Karte und Buttons), monogram (optional, Buchstabe der Kachel),
--   scoreLabel (Spalte der Bestenliste, Standard "PUNKTE"), secondaryLabel (optionale zweite Spalte),
--   module = { Create(parent), Start(modeId), Pause(), Stop(reason), IsPaused() } }
addonTable.FlightGames = addonTable.FlightGames or {}

addonTable.FlightHubUi = {}
local FlightHubUi = addonTable.FlightHubUi

-- Inhaltsfläche (Titelleiste + Body). Themes legen nur Rahmen drumherum, die Spiele sehen immer
-- exakt FRAME_WIDTH x BODY_HEIGHT.
local FRAME_WIDTH = 372
local MINIMIZED_WIDTH = 250
local TITLE_HEIGHT = 30
local BODY_HEIGHT = 466
local MAX_CHROME_HEIGHT = 62    -- größter Theme-Rahmen oben + unten (Smartphone)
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
local CLOCK_INTERVAL = 10
local WHITE = "Interface\\Buttons\\WHITE8X8"
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local FONT_FRIZ = "Fonts\\FRIZQT__.TTF"
local FONT_ARIAL = "Fonts\\ARIALN.TTF"
local FONT_MORPHEUS = "Fonts\\MORPHEUS.TTF"
local CLICK_SOUND = SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "
local ACCENT = { 0.25, 0.58, 1 }
local LIDL_RED = { 1, 0.15, 0.15 }
local NONE = { 0, 0, 0, 0 }

local frame
local titleBar
local titleText
local minimizeButton
local menuButton
local body
local menuPanel
local gameContainer
local gameBackdrop
local menuEntries = {}
local activeGame
local view = "menu"             -- menu | game | leaderboard
local testMode = false
local windowDecor = {}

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

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

-- ---------------------------------------------------------------------------
-- Gestaltungs-Helfer
-- ---------------------------------------------------------------------------

local function RGBA(color, alpha)
    return { color[1], color[2], color[3], alpha }
end

local function Scale(color, factor, alpha)
    return { color[1] * factor, color[2] * factor, color[3] * factor, alpha or 1 }
end

local function Lighten(color, amount)
    return {
        color[1] + (1 - color[1]) * amount,
        color[2] + (1 - color[2]) * amount,
        color[3] + (1 - color[3]) * amount,
        1,
    }
end

-- Farben als { r, g, b, a }. HORIZONTAL: from = links. VERTICAL: from = unten.
local function ApplyGradient(texture, orientation, from, to)
    texture:SetColorTexture(1, 1, 1, 1)
    texture:SetGradient(orientation,
        CreateColor(from[1], from[2], from[3], from[4]),
        CreateColor(to[1], to[2], to[3], to[4]))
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

-- Einfarbige Fläche mit optional abgerundeten Ecken (Viertelkreise aus der Portrait-Maske).
-- Die Teile überlappen nicht, damit halbtransparente Flächen gleichmäßig aussehen.
local CORNERS = {
    { "TOPLEFT", 1, -1, 0, 0.5, 0, 0.5 },
    { "TOPRIGHT", -1, -1, 0.5, 1, 0, 0.5 },
    { "BOTTOMLEFT", 1, 1, 0, 0.5, 0.5, 1 },
    { "BOTTOMRIGHT", -1, 1, 0.5, 1, 0.5, 1 },
}

local function CreateSurface(owner, layer, sublevel, inset)
    inset = inset or 0
    local surface = { radius = 0, shown = true }
    local center = owner:CreateTexture(nil, layer, nil, sublevel)
    local top = owner:CreateTexture(nil, layer, nil, sublevel)
    local bottom = owner:CreateTexture(nil, layer, nil, sublevel)
    local corners = {}
    for index, corner in ipairs(CORNERS) do
        local texture = owner:CreateTexture(nil, layer, nil, sublevel)
        texture:SetTexture(CIRCLE)
        texture:SetTexCoord(corner[4], corner[5], corner[6], corner[7])
        texture:SetPoint(corner[1], owner, corner[1], corner[2] * inset, corner[3] * inset)
        corners[index] = texture
    end

    local function Refresh()
        local rounded = surface.radius > 0
        center:SetShown(surface.shown)
        top:SetShown(surface.shown and rounded)
        bottom:SetShown(surface.shown and rounded)
        for _, texture in ipairs(corners) do
            texture:SetShown(surface.shown and rounded)
        end
    end

    function surface:SetRadius(radius)
        self.radius = radius
        center:ClearAllPoints()
        if radius > 0 then
            center:SetPoint("TOPLEFT", owner, "TOPLEFT", inset, -inset - radius)
            center:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -inset, inset + radius)
            top:ClearAllPoints()
            top:SetPoint("TOPLEFT", owner, "TOPLEFT", inset + radius, -inset)
            top:SetPoint("TOPRIGHT", owner, "TOPRIGHT", -inset - radius, -inset)
            top:SetHeight(radius)
            bottom:ClearAllPoints()
            bottom:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", inset + radius, inset)
            bottom:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -inset - radius, inset)
            bottom:SetHeight(radius)
            for _, texture in ipairs(corners) do
                texture:SetSize(radius, radius)
            end
        else
            center:SetPoint("TOPLEFT", owner, "TOPLEFT", inset, -inset)
            center:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -inset, inset)
        end
        Refresh()
    end

    function surface:SetColor(color)
        center:SetColorTexture(color[1], color[2], color[3], color[4])
        top:SetColorTexture(color[1], color[2], color[3], color[4])
        bottom:SetColorTexture(color[1], color[2], color[3], color[4])
        for _, texture in ipairs(corners) do
            texture:SetVertexColor(color[1], color[2], color[3], color[4])
        end
    end

    function surface:SetShown(shown)
        self.shown = shown and true or false
        Refresh()
    end

    surface:SetRadius(0)
    return surface
end

local function AddShine(owner, strength)
    local shine = owner:CreateTexture(nil, "ARTWORK")
    shine:SetPoint("TOPLEFT", owner, "TOPLEFT", 1, -1)
    shine:SetPoint("TOPRIGHT", owner, "TOPRIGHT", -1, -1)
    shine:SetHeight(math.max(1, owner:GetHeight() / 2))
    ApplyGradient(shine, "VERTICAL", { 1, 1, 1, 0 }, { 1, 1, 1, strength })
    return shine
end

local function FirstLetter(text)
    return text:match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
end

-- ---------------------------------------------------------------------------
-- Themes
-- ---------------------------------------------------------------------------

-- Jede Button-Funktion liefert Hintergrund, Rahmen und Textfarbe für style (solid | ghost)
-- und state (normal | hover | selected).
local function ModernButton(style, state, accent)
    if state == "selected" then
        return Scale(accent, 0.3, 0.95), Scale(accent, 0.8, 0.8), { 1, 1, 1 }
    elseif style == "ghost" then
        if state == "hover" then
            return { 1, 1, 1, 0.07 }, { 1, 1, 1, 0.28 }, { 0.95, 0.96, 1 }
        end
        return { 1, 1, 1, 0.03 }, { 1, 1, 1, 0.12 }, { 0.7, 0.74, 0.82 }
    elseif state == "hover" then
        return Scale(accent, 0.32, 0.95), Scale(accent, 0.75, 0.75), { 1, 1, 1 }
    end
    return Scale(accent, 0.18, 0.95), Scale(accent, 0.55, 0.55), { 0.88, 0.9, 0.95 }
end

local function PhoneButton(style, state, accent)
    if state == "selected" then
        return Scale(accent, 0.6), NONE, { 1, 1, 1 }
    elseif style == "ghost" then
        if state == "hover" then
            return { 1, 1, 1, 0.16 }, NONE, { 1, 1, 1 }
        end
        return { 1, 1, 1, 0.09 }, NONE, { 0.86, 0.88, 0.92 }
    elseif state == "hover" then
        return Scale(accent, 0.72), NONE, { 1, 1, 1 }
    end
    return Scale(accent, 0.56), NONE, { 1, 1, 1 }
end

-- Die Schriftrolle färbt alle Buttons einheitlich, die Akzentfarbe des Spiels bleibt ungenutzt.
local function ScrollButton(style, state, _)
    if state == "selected" then
        return { 0.36, 0.22, 0.1, 0.9 }, { 0.25, 0.14, 0.06, 1 }, { 0.97, 0.9, 0.74 }
    elseif style == "ghost" then
        if state == "hover" then
            return { 0.45, 0.3, 0.12, 0.22 }, { 0.35, 0.2, 0.08, 0.8 }, { 0.25, 0.13, 0.05 }
        end
        return { 0.45, 0.3, 0.12, 0.1 }, { 0.35, 0.2, 0.08, 0.45 }, { 0.32, 0.2, 0.09 }
    elseif state == "hover" then
        return { 0.58, 0.15, 0.1, 0.95 }, { 0.3, 0.06, 0.04, 1 }, { 1, 0.93, 0.78 }
    end
    return { 0.46, 0.11, 0.07, 0.92 }, { 0.28, 0.06, 0.04, 1 }, { 0.97, 0.88, 0.72 }
end

local THEMES = {
    modern = {
        name = "Modern",
        fonts = { body = FONT_FRIZ, heading = FONT_FRIZ },
        fontDelta = { body = 0, heading = 0 },
        shadow = 0.6,
        layout = { padX = 1, padTop = 1, padBottom = 1 },
        decor = "modern",
        window = { bg = { 0.022, 0.026, 0.045, 0.96 }, border = { 0.18, 0.42, 0.78, 0.95 } },
        titleBar = {
            gradient = { { 0.05, 0.18, 0.38, 0.95 }, { 0.03, 0.05, 0.1, 0.95 } },
            line = { { 0.25, 0.5, 0.85, 0.7 }, { 1, 0.15, 0.15, 0.25 } },
            logo = "modern",
        },
        text = {
            primary = { 1, 1, 1 }, secondary = { 0.62, 0.66, 0.74 }, muted = { 0.48, 0.52, 0.6 },
            eyebrow = { 0.45, 0.6, 0.85 }, record = { 1, 0.82, 0.2 }, first = { 0.45, 0.85, 1 },
            header = { 0.55, 0.62, 0.75 }, title = { 1, 1, 1 },
        },
        separator = { { 0.25, 0.58, 1, 0.35 }, { 0.25, 0.58, 1, 0 } },
        card = {
            bg = { 0.05, 0.058, 0.085, 0.95 }, hoverBg = { 0.05, 0.058, 0.085, 0.95 }, radius = 0,
            border = { 1, 1, 1, 0.07 }, hoverBorder = "accent", glow = true, bar = true, tile = "modern",
        },
        button = ModernButton,
        buttonRadius = 0,
        buttonShine = true,
        scrollbar = { track = { 1, 1, 1, 0.06 }, thumb = Scale(ACCENT, 0.8, 0.7) },
        leaderboard = { stripe = { 1, 1, 1, 0.04 }, highlight = { 1, 0.82, 0.2 } },
    },

    phone = {
        name = "Smartphone",
        fonts = { body = FONT_ARIAL, heading = FONT_ARIAL },
        fontDelta = { body = 1, heading = 2 },
        shadow = 0,
        layout = { padX = 12, padTop = 34, padBottom = 28, minimized = { padX = 12, padTop = 12, padBottom = 12 } },
        decor = "phone",
        window = { bg = NONE, border = NONE },
        titleBar = { line = { { 1, 1, 1, 0.08 }, { 1, 1, 1, 0.08 } }, logo = "phone" },
        text = {
            primary = { 1, 1, 1 }, secondary = { 0.6, 0.62, 0.68 }, muted = { 0.45, 0.47, 0.52 },
            eyebrow = { 0.55, 0.6, 0.7 }, record = { 1, 0.8, 0.3 }, first = { 0.45, 0.8, 1 },
            header = { 0.55, 0.58, 0.65 }, title = { 1, 1, 1 },
        },
        separator = { { 1, 1, 1, 0 }, { 1, 1, 1, 0 } },
        card = {
            bg = { 0.11, 0.115, 0.13, 1 }, hoverBg = { 0.145, 0.15, 0.17, 1 }, radius = 12, tile = "app",
        },
        button = PhoneButton,
        buttonRadius = "pill",
        scrollbar = { track = NONE, thumb = { 1, 1, 1, 0.3 } },
        leaderboard = { stripe = { 1, 1, 1, 0.03 }, highlight = { 1, 0.8, 0.3 } },
    },

    scroll = {
        name = "Schriftrolle",
        fonts = { body = FONT_FRIZ, heading = FONT_MORPHEUS },
        fontDelta = { body = 0, heading = 3 },
        shadow = 0,
        layout = { padX = 16, padTop = 24, padBottom = 24 },
        decor = "scroll",
        window = { bg = NONE, border = NONE },
        titleBar = { line = { { 0.4, 0.24, 0.1, 0.7 }, { 0.4, 0.24, 0.1, 0 } }, logo = "seal" },
        text = {
            primary = { 0.24, 0.14, 0.06 }, secondary = { 0.38, 0.26, 0.14 }, muted = { 0.5, 0.4, 0.27 },
            eyebrow = { 0.55, 0.15, 0.08 }, record = { 0.55, 0.15, 0.08 }, first = { 0.2, 0.33, 0.55 },
            header = { 0.42, 0.29, 0.15 }, title = { 0.24, 0.14, 0.06 },
        },
        separator = { { 0.4, 0.24, 0.1, 0.6 }, { 0.4, 0.24, 0.1, 0 } },
        card = {
            bg = { 0.45, 0.3, 0.12, 0.06 }, hoverBg = { 0.45, 0.3, 0.12, 0.13 }, radius = 0,
            border = { 0.35, 0.2, 0.08, 0.3 }, hoverBorder = { 0.35, 0.2, 0.08, 0.7 }, tile = "seal",
        },
        button = ScrollButton,
        buttonRadius = 0,
        scrollbar = { track = { 0.35, 0.2, 0.08, 0.15 }, thumb = { 0.45, 0.12, 0.07, 0.7 } },
        leaderboard = { stripe = { 0.4, 0.25, 0.1, 0.07 }, highlight = { 0.6, 0.15, 0.08 } },
        gameBackdrop = { bg = { 0.1, 0.075, 0.05, 0.97 }, border = { 0.3, 0.18, 0.07, 1 } },
    },
}
local THEME_ORDER = { "scroll", "modern", "phone" }

local theme = THEMES.scroll
local themeHooks = {}

-- Registriert eine Stilfunktion: läuft sofort und bei jedem Theme-Wechsel erneut.
local function OnTheme(apply)
    table.insert(themeHooks, apply)
    apply(theme)
end

-- role: "body" | "heading"; colorKey: Schlüssel aus theme.text oder nil, wenn der Aufrufer selbst färbt.
local function CreateText(parent, size, role, colorKey)
    local text = parent:CreateFontString(nil, "OVERLAY")
    role = role or "body"
    OnTheme(function(current)
        text:SetFont(current.fonts[role], size + current.fontDelta[role], "")
        text:SetShadowOffset(1, -1)
        text:SetShadowColor(0, 0, 0, current.shadow)
        if colorKey then
            local color = current.text[colorKey]
            text:SetTextColor(color[1], color[2], color[3])
        end
    end)
    if not colorKey then
        text:SetTextColor(1, 1, 1)
    end
    return text
end

local function SetTextColor(text, colorKey)
    local color = theme.text[colorKey]
    text:SetTextColor(color[1], color[2], color[3])
end

-- ---------------------------------------------------------------------------
-- Buttons
-- ---------------------------------------------------------------------------

-- Ein deaktivierter Button gilt als ausgewählt (z. B. der aktive Reiter der Bestenliste).
local function UpdateFlatButton(button)
    local state = "normal"
    if not button:IsEnabled() then
        state = "selected"
    elseif button.hovered then
        state = "hover"
    end
    local background, border, text = theme.button(button.style, state, button.accent)
    button.surface:SetColor(background)
    button.setBorder(border[1], border[2], border[3], border[4])
    button.label:SetTextColor(text[1], text[2], text[3])
end

local function CreateFlatButton(parent, width, height, style, accent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height)
    button.style = style or "solid"
    button.accent = accent or ACCENT

    button.surface = CreateSurface(button, "BACKGROUND", 0)
    button.setBorder = CreateBorder(button)
    button.shine = AddShine(button, button.style == "solid" and 0.05 or 0.03)

    button.label = CreateText(button, 11, "body")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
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

    OnTheme(function(current)
        local radius = current.buttonRadius == "pill" and math.floor(height / 2) or current.buttonRadius
        button.surface:SetRadius(radius)
        button.shine:SetShown(current.buttonShine == true)
        UpdateFlatButton(button)
    end)
    return button
end

local function SetButtonAccent(button, accent)
    button.accent = accent or ACCENT
    UpdateFlatButton(button)
end

-- ---------------------------------------------------------------------------
-- Fenster
-- ---------------------------------------------------------------------------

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

local function UpdateGameBackdrop()
    local style = theme.gameBackdrop
    gameBackdrop.background:SetShown(view == "game" and style ~= nil)
    if style then
        gameBackdrop.background:SetColorTexture(style.bg[1], style.bg[2], style.bg[3], style.bg[4])
        gameBackdrop.setBorder(style.border[1], style.border[2], style.border[3], view == "game" and style.border[4] or 0)
    else
        gameBackdrop.setBorder(0, 0, 0, 0)
    end
end

local function ApplyLayout()
    local minimized = IsMinimized()
    local layout = minimized and theme.layout.minimized or theme.layout
    local width = minimized and MINIMIZED_WIDTH or FRAME_WIDTH

    frame:SetSize(width + 2 * layout.padX,
        layout.padTop + TITLE_HEIGHT + (minimized and 0 or BODY_HEIGHT) + layout.padBottom)
    titleBar:ClearAllPoints()
    titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", layout.padX, -layout.padTop)
    titleBar:SetSize(width, TITLE_HEIGHT)

    for name, decor in pairs(windowDecor) do
        decor.SetActive(theme.decor == name, minimized)
    end

    body:SetShown(not minimized)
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
            local colorKey = "primary"
            if entry.isMe then
                colorKey = "record"
            elseif item.rank == 1 then
                colorKey = "first"
            end
            SetTextColor(row.name, colorKey)
            SetTextColor(row.score, colorKey)
            row.highlight:SetShown(entry.isMe)
        end
    end
    leaderboardEmptyText:SetShown(#entries == 0)
end

local function CreateLeaderboard()
    leaderboardPanel = CreateFrame("Frame", nil, body)
    leaderboardPanel:SetAllPoints()
    leaderboardPanel:Hide()

    leaderboardHeading = CreateText(leaderboardPanel, 16, "heading", "primary")
    leaderboardHeading:SetPoint("TOP", leaderboardPanel, "TOP", 0, -14)

    leaderboardSubheading = CreateText(leaderboardPanel, 11, "body", "secondary")
    leaderboardSubheading:SetPoint("TOP", leaderboardHeading, "BOTTOM", 0, -6)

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

    local function Column(parent, size, anchor, x, justify, colorKey)
        local text = CreateText(parent, size, "body", colorKey)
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
        local text = Column(header, 10, column[2], column[3], column[4], "header")
        text:SetText(column[1])
        headers[index] = text
    end
    leaderboardSecondaryHeader = headers[3]
    leaderboardScoreHeader = headers[4]

    local headerLine = header:CreateTexture(nil, "ARTWORK")
    headerLine:SetHeight(1)
    headerLine:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
    headerLine:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
    OnTheme(function(current)
        ApplyGradient(headerLine, "HORIZONTAL", current.separator[1], current.separator[2])
    end)

    for index = 1, LEADERBOARD_ROWS do
        local row = CreateFrame("Frame", nil, leaderboardPanel)
        row:SetSize(CARD_WIDTH, LEADERBOARD_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", leaderboardPanel, "TOPLEFT", 16, -110 - (index - 1) * LEADERBOARD_ROW_HEIGHT)

        local stripe = row:CreateTexture(nil, "BACKGROUND")
        stripe:SetAllPoints()
        row.highlight = row:CreateTexture(nil, "BORDER")
        row.highlight:SetAllPoints()
        OnTheme(function(current)
            local color = current.leaderboard.stripe
            stripe:SetColorTexture(color[1], color[2], color[3], index % 2 == 0 and color[4] or 0)
            ApplyGradient(row.highlight, "HORIZONTAL", RGBA(current.leaderboard.highlight, 0.2),
                RGBA(current.leaderboard.highlight, 0.04))
        end)

        row.rank = Column(row, 11, "LEFT", 4, "LEFT", "secondary")
        row.name = Column(row, 12, "LEFT", 34, "LEFT")
        row.name:SetWidth(170)
        row.name:SetWordWrap(false)
        row.lines = Column(row, 11, "RIGHT", -96, "RIGHT", "secondary")
        row.score = Column(row, 12, "RIGHT", -6, "RIGHT")
        leaderboardRows[index] = row
    end

    leaderboardEmptyText = CreateText(leaderboardPanel, 12, "body", "muted")
    leaderboardEmptyText:SetPoint("TOP", leaderboardPanel, "TOP", 0, -150)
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
                SetTextColor(record, "record")
            else
                record:SetText("Noch kein Rekord")
                SetTextColor(record, "muted")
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
    UpdateGameBackdrop()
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

    local background = CreateSurface(card, "BACKGROUND", -8)

    local glow = card:CreateTexture(nil, "BACKGROUND", nil, -7)
    glow:SetAllPoints()
    ApplyGradient(glow, "HORIZONTAL", RGBA(accent, 1), RGBA(accent, 0))

    local setBorder = CreateBorder(card)

    local bar = card:CreateTexture(nil, "ARTWORK")
    bar:SetWidth(2)
    bar:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    bar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    bar:SetColorTexture(accent[1] * 0.8, accent[2] * 0.8, accent[3] * 0.8, 0.9)

    -- Spielsymbol: Kachel mit Anfangsbuchstaben, neben Titel und Beschreibung.
    -- Je nach Theme eine kantige Kachel, ein App-Icon oder ein Wachssiegel.
    local tile = CreateFrame("Frame", nil, card)
    tile:SetSize(TILE_SIZE, TILE_SIZE)
    tile:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -10)
    local tileGradient = tile:CreateTexture(nil, "BACKGROUND")
    tileGradient:SetAllPoints()
    ApplyGradient(tileGradient, "VERTICAL", Scale(accent, 0.18), Scale(accent, 0.38))
    local tileSurface = CreateSurface(tile, "BACKGROUND", 1)
    local setTileBorder = CreateBorder(tile)
    local letter = CreateText(tile, 16, "heading")
    letter:SetPoint("CENTER", tile, "CENTER", 1, 0)
    letter:SetText(game.monogram or FirstLetter(game.title))

    local title = CreateText(card, 14, "heading", "primary")
    title:SetPoint("TOPLEFT", tile, "TOPRIGHT", 10, -1)
    title:SetText(game.title)

    local description = CreateText(card, 11, "body", "secondary")
    description:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    description:SetWidth(CARD_WIDTH - TILE_SIZE - 38)
    description:SetJustifyH("LEFT")
    description:SetWordWrap(false)
    description:SetText(game.description)

    local entry = { game = game, records = {} }

    local function ApplyHoverStyle()
        local style = theme.card
        local hovered = entry.hovered
        background:SetColor(hovered and style.hoverBg or style.bg)
        glow:SetAlpha(hovered and 0.12 or 0.05)
        local border = hovered and style.hoverBorder or style.border
        if border == "accent" then
            border = RGBA(accent, 0.35)
        end
        border = border or NONE
        setBorder(border[1], border[2], border[3], border[4])
    end

    -- Hover ohne OnUpdate: Karte und ihre Buttons prüfen beim Betreten/Verlassen, ob die Maus noch drauf ist.
    local function UpdateHover()
        local hovered = card:IsMouseOver()
        if hovered ~= entry.hovered then
            entry.hovered = hovered
            ApplyHoverStyle()
        end
    end
    card:SetScript("OnEnter", UpdateHover)
    card:SetScript("OnLeave", UpdateHover)
    card:SetScript("OnShow", UpdateHover)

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

        local record = CreateText(card, 10, "body")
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

    OnTheme(function(current)
        local style = current.card
        background:SetRadius(style.radius)
        glow:SetShown(style.glow == true)
        bar:SetShown(style.bar == true)

        local tileStyle = style.tile
        tileGradient:SetShown(tileStyle == "modern")
        tileSurface:SetShown(tileStyle == "app" or tileStyle == "seal")
        if tileStyle == "modern" then
            setTileBorder(accent[1] * 0.7, accent[2] * 0.7, accent[3] * 0.7, 0.7)
            local light = Lighten(accent, 0.55)
            letter:SetTextColor(light[1], light[2], light[3])
        elseif tileStyle == "app" then
            setTileBorder(0, 0, 0, 0)
            tileSurface:SetRadius(8)
            tileSurface:SetColor(Scale(accent, 0.75))
            letter:SetTextColor(1, 1, 1)
        elseif tileStyle == "seal" then
            setTileBorder(0, 0, 0, 0)
            tileSurface:SetRadius(TILE_SIZE / 2)
            tileSurface:SetColor({ 0.5, 0.12, 0.08, 1 })
            letter:SetTextColor(0.97, 0.88, 0.72)
        end
        ApplyHoverStyle()
    end)

    table.insert(menuEntries, entry)
end

local SetTheme

local function CreateMenu()
    menuPanel = CreateFrame("Frame", nil, body)
    menuPanel:SetAllPoints()

    local games = addonTable.FlightGames

    -- Kopfbereich
    local eyebrow = CreateText(menuPanel, 9, "body", "eyebrow")
    eyebrow:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 18, -14)
    eyebrow:SetText("BORDUNTERHALTUNG")

    local heading = CreateText(menuPanel, 19, "heading", "primary")
    heading:SetPoint("TOPLEFT", eyebrow, "BOTTOMLEFT", 0, -4)
    heading:SetText("Langer Flug?")

    local subheading = CreateText(menuPanel, 11, "body", "secondary")
    subheading:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -4)
    subheading:SetText("Vertreib dir die Zeit mit einem Minispiel.")

    -- Links-/Rechtsklick schaltet durch die Designs.
    local themeButton = CreateFlatButton(menuPanel, 130, 20, "ghost")
    themeButton:SetPoint("TOPRIGHT", menuPanel, "TOPRIGHT", -16, -16)
    themeButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    themeButton:SetScript("OnClick", function(_, mouseButton)
        local current = 1
        for index, id in ipairs(THEME_ORDER) do
            if THEMES[id] == theme then
                current = index
            end
        end
        local step = mouseButton == "RightButton" and -1 or 1
        PlaySound(CLICK_SOUND)
        SetTheme(THEME_ORDER[(current - 1 + step) % #THEME_ORDER + 1])
    end)
    OnTheme(function(current)
        themeButton:SetText("Design: " .. current.name)
    end)

    local separator = menuPanel:CreateTexture(nil, "ARTWORK")
    separator:SetHeight(1)
    separator:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 16, -(MENU_LIST_TOP - 9))
    separator:SetPoint("TOPRIGHT", menuPanel, "TOPRIGHT", -16, -(MENU_LIST_TOP - 9))
    OnTheme(function(current)
        ApplyGradient(separator, "HORIZONTAL", current.separator[1], current.separator[2])
    end)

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

        thumb = menuPanel:CreateTexture(nil, "OVERLAY")
        thumb:SetWidth(2)
        thumb:SetHeight(viewportHeight * viewportHeight / contentHeight)

        OnTheme(function(current)
            local trackColor, thumbColor = current.scrollbar.track, current.scrollbar.thumb
            track:SetColorTexture(trackColor[1], trackColor[2], trackColor[3], trackColor[4])
            thumb:SetColorTexture(thumbColor[1], thumbColor[2], thumbColor[3], thumbColor[4])
        end)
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

-- ---------------------------------------------------------------------------
-- Fensterrahmen der Themes
-- ---------------------------------------------------------------------------

local function CreateModernDecor()
    -- Leichter Farbverlauf von oben, damit das Fenster nicht flach wirkt.
    local ambient = frame:CreateTexture(nil, "BACKGROUND", nil, 7)
    ambient:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    ambient:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
    ambient:SetHeight(220)
    ApplyGradient(ambient, "VERTICAL", { 0.04, 0.07, 0.14, 0 }, { 0.05, 0.1, 0.2, 0.5 })

    return {
        SetActive = function(active, minimized)
            ambient:SetShown(active and not minimized)
        end,
    }
end

local function CreatePhoneDecor()
    local rim = CreateSurface(frame, "BACKGROUND", -8, 0)
    rim:SetColor({ 0.3, 0.31, 0.34, 1 })
    local bezel = CreateSurface(frame, "BACKGROUND", -7, 2)
    bezel:SetColor({ 0.06, 0.06, 0.07, 1 })
    local screen = CreateSurface(frame, "BACKGROUND", -6, 9)
    screen:SetColor({ 0.035, 0.037, 0.045, 1 })

    -- Lautstärke links, Power rechts
    local sideButtons = {}
    for _, button in ipairs({
        { "TOPRIGHT", "TOPLEFT", 1, -110, 30 },
        { "TOPRIGHT", "TOPLEFT", 1, -148, 30 },
        { "TOPLEFT", "TOPRIGHT", -1, -128, 52 },
    }) do
        local texture = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
        texture:SetSize(3, button[5])
        texture:SetPoint(button[1], frame, button[2], button[3], button[4])
        texture:SetColorTexture(0.24, 0.25, 0.28, 1)
        table.insert(sideButtons, texture)
    end

    local statusBar = CreateFrame("Frame", nil, frame)
    statusBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 9, -9)
    statusBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -9, -9)
    statusBar:SetHeight(25)

    local clock = statusBar:CreateFontString(nil, "OVERLAY")
    clock:SetFont(FONT_ARIAL, 12, "")
    clock:SetTextColor(1, 1, 1)
    clock:SetPoint("LEFT", statusBar, "LEFT", 22, 0)
    local function UpdateClock()
        clock:SetText(date("%H:%M"))
    end
    statusBar:SetScript("OnShow", UpdateClock)
    C_Timer.NewTicker(CLOCK_INTERVAL, function()
        if statusBar:IsVisible() then
            UpdateClock()
        end
    end)

    local island = CreateFrame("Frame", nil, statusBar)
    island:SetSize(78, 20)
    island:SetPoint("CENTER", statusBar, "CENTER", 0, 0)
    local islandSurface = CreateSurface(island, "BACKGROUND", 0)
    islandSurface:SetRadius(10)
    islandSurface:SetColor({ 0, 0, 0, 1 })

    local battery = CreateFrame("Frame", nil, statusBar)
    battery:SetSize(20, 10)
    battery:SetPoint("RIGHT", statusBar, "RIGHT", -24, 0)
    CreateBorder(battery)(1, 1, 1, 0.7)
    local level = battery:CreateTexture(nil, "ARTWORK")
    level:SetPoint("TOPLEFT", battery, "TOPLEFT", 2, -2)
    level:SetPoint("BOTTOMLEFT", battery, "BOTTOMLEFT", 2, 2)
    level:SetWidth(12)
    level:SetColorTexture(1, 1, 1, 0.9)
    local nub = battery:CreateTexture(nil, "ARTWORK")
    nub:SetSize(2, 4)
    nub:SetPoint("LEFT", battery, "RIGHT", 0, 0)
    nub:SetColorTexture(1, 1, 1, 0.7)
    for index = 1, 4 do
        local signal = statusBar:CreateTexture(nil, "ARTWORK")
        signal:SetSize(3, 2 + index * 2)
        signal:SetPoint("BOTTOMRIGHT", battery, "BOTTOMLEFT", -6 - (4 - index) * 5, 0)
        signal:SetColorTexture(1, 1, 1, 0.9)
    end

    local homeIndicator = CreateFrame("Frame", nil, frame)
    homeIndicator:SetSize(110, 5)
    homeIndicator:SetPoint("BOTTOM", frame, "BOTTOM", 0, 16)
    local homeSurface = CreateSurface(homeIndicator, "ARTWORK", 0)
    homeSurface:SetRadius(2)
    homeSurface:SetColor({ 1, 1, 1, 0.5 })

    return {
        SetActive = function(active, minimized)
            rim:SetShown(active)
            bezel:SetShown(active)
            screen:SetShown(active)
            rim:SetRadius(minimized and 22 or 36)
            bezel:SetRadius(minimized and 20 or 34)
            screen:SetRadius(minimized and 13 or 27)

            local full = active and not minimized
            statusBar:SetShown(full)
            homeIndicator:SetShown(full)
            for _, texture in ipairs(sideButtons) do
                texture:SetShown(full)
            end
        end,
    }
end

local function CreateScrollDecor()
    local regions = {}
    local function Add(region)
        table.insert(regions, region)
        return region
    end

    local paper = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -7))
    paper:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -12)
    paper:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 12)
    paper:SetColorTexture(0.87, 0.78, 0.6, 1)

    local edgeColor = { 0.45, 0.3, 0.13 }
    local leftEdge = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -6))
    leftEdge:SetPoint("TOPLEFT", paper, "TOPLEFT")
    leftEdge:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT")
    leftEdge:SetWidth(30)
    ApplyGradient(leftEdge, "HORIZONTAL", RGBA(edgeColor, 0.4), RGBA(edgeColor, 0))

    local rightEdge = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -6))
    rightEdge:SetPoint("TOPRIGHT", paper, "TOPRIGHT")
    rightEdge:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT")
    rightEdge:SetWidth(30)
    ApplyGradient(rightEdge, "HORIZONTAL", RGBA(edgeColor, 0), RGBA(edgeColor, 0.4))

    local shadowColor = { 0.3, 0.18, 0.07 }
    local topShadow = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -5))
    topShadow:SetPoint("TOPLEFT", paper, "TOPLEFT")
    topShadow:SetPoint("TOPRIGHT", paper, "TOPRIGHT")
    topShadow:SetHeight(16)
    ApplyGradient(topShadow, "VERTICAL", RGBA(shadowColor, 0), RGBA(shadowColor, 0.45))

    local bottomShadow = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -5))
    bottomShadow:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT")
    bottomShadow:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT")
    bottomShadow:SetHeight(16)
    ApplyGradient(bottomShadow, "VERTICAL", RGBA(shadowColor, 0.45), RGBA(shadowColor, 0))

    -- Holzstäbe oben und unten, mit runden Knäufen an den Enden.
    local function CreateRod(point)
        local rod = Add(CreateFrame("Frame", nil, frame))
        rod:SetHeight(18)
        local y = point == "TOP" and -3 or 3
        rod:SetPoint(point .. "LEFT", frame, point .. "LEFT", 8, y)
        rod:SetPoint(point .. "RIGHT", frame, point .. "RIGHT", -8, y)

        local upper = rod:CreateTexture(nil, "ARTWORK")
        upper:SetPoint("TOPLEFT")
        upper:SetPoint("TOPRIGHT")
        upper:SetHeight(9)
        ApplyGradient(upper, "VERTICAL", { 0.5, 0.31, 0.14, 1 }, { 0.72, 0.52, 0.3, 1 })

        local lower = rod:CreateTexture(nil, "ARTWORK")
        lower:SetPoint("BOTTOMLEFT")
        lower:SetPoint("BOTTOMRIGHT")
        lower:SetHeight(9)
        ApplyGradient(lower, "VERTICAL", { 0.24, 0.13, 0.05, 1 }, { 0.5, 0.31, 0.14, 1 })

        for _, side in ipairs({ "LEFT", "RIGHT" }) do
            local knob = CreateFrame("Frame", nil, rod)
            knob:SetSize(12, 24)
            knob:SetPoint(side, rod, side, side == "LEFT" and -7 or 7, 0)
            local outer = CreateSurface(knob, "ARTWORK", 0, 0)
            outer:SetRadius(6)
            outer:SetColor({ 0.3, 0.18, 0.07, 1 })
            local inner = CreateSurface(knob, "ARTWORK", 1, 2)
            inner:SetRadius(4)
            inner:SetColor({ 0.62, 0.45, 0.2, 1 })
        end
    end
    CreateRod("TOP")
    CreateRod("BOTTOM")

    return {
        SetActive = function(active)
            for _, region in ipairs(regions) do
                region:SetShown(active)
            end
        end,
    }
end

local function CreateTitleBar()
    titleBar = CreateFrame("Frame", nil, frame)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    titleBar:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    local titleGradient = titleBar:CreateTexture(nil, "BACKGROUND")
    titleGradient:SetAllPoints()

    local titleLine = titleBar:CreateTexture(nil, "ARTWORK")
    titleLine:SetHeight(1)
    titleLine:SetPoint("BOTTOMLEFT", titleBar, "BOTTOMLEFT", 0, 0)
    titleLine:SetPoint("BOTTOMRIGHT", titleBar, "BOTTOMRIGHT", 0, 0)

    local logo = CreateFrame("Frame", nil, titleBar)
    logo:SetSize(18, 18)
    logo:SetPoint("LEFT", titleBar, "LEFT", 7, 0)
    local logoGradient = logo:CreateTexture(nil, "BACKGROUND")
    logoGradient:SetAllPoints()
    ApplyGradient(logoGradient, "VERTICAL", { 0.06, 0.2, 0.45, 1 }, { 0.15, 0.4, 0.75, 1 })
    local logoSurface = CreateSurface(logo, "BACKGROUND", 1)
    local setLogoBorder = CreateBorder(logo)
    local logoDot = logo:CreateTexture(nil, "OVERLAY")
    logoDot:SetSize(4, 4)
    logoDot:SetPoint("TOPRIGHT", logo, "TOPRIGHT", -2, -2)
    logoDot:SetColorTexture(LIDL_RED[1], LIDL_RED[2], LIDL_RED[3], 1)
    local logoLetter = CreateText(logo, 12, "heading")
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

    titleText = CreateText(titleBar, 12, "body", "title")
    titleText:SetPoint("LEFT", logo, "RIGHT", 7, 0)
    titleText:SetPoint("RIGHT", minimizeButton, "LEFT", -6, 0)
    titleText:SetJustifyH("LEFT")
    titleText:SetWordWrap(false)

    OnTheme(function(current)
        local style = current.titleBar
        titleGradient:SetShown(style.gradient ~= nil)
        if style.gradient then
            ApplyGradient(titleGradient, "HORIZONTAL", style.gradient[1], style.gradient[2])
        end
        ApplyGradient(titleLine, "HORIZONTAL", style.line[1], style.line[2])

        local logoStyle = style.logo
        logoGradient:SetShown(logoStyle == "modern")
        logoSurface:SetShown(logoStyle == "phone" or logoStyle == "seal")
        logoDot:SetShown(logoStyle ~= "seal")
        if logoStyle == "modern" then
            setLogoBorder(0.45, 0.65, 0.95, 0.7)
            logoLetter:SetTextColor(1, 1, 1)
        elseif logoStyle == "phone" then
            setLogoBorder(0, 0, 0, 0)
            logoSurface:SetRadius(5)
            logoSurface:SetColor({ 0.15, 0.4, 0.8, 1 })
            logoLetter:SetTextColor(1, 1, 1)
        elseif logoStyle == "seal" then
            setLogoBorder(0, 0, 0, 0)
            logoSurface:SetRadius(9)
            logoSurface:SetColor({ 0.5, 0.12, 0.08, 1 })
            logoLetter:SetTextColor(0.97, 0.88, 0.72)
        end
    end)
end

local function Initialize()
    if frame then
        return
    end

    theme = THEMES[GetHubSettings().theme] or THEMES.scroll

    frame = CreateFrame("Frame", "LidlRouletteFlightHubFrame", UIParent, "BackdropTemplate")
    frame:SetFrameStrata("HIGH")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    local scale = math.min(1, (UIParent:GetHeight() - 40) / (TITLE_HEIGHT + BODY_HEIGHT + MAX_CHROME_HEIGHT))
    frame:SetScale(math.max(0.5, scale))
    frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    RestorePosition()

    -- Auch am Rahmen (Smartphone-Gehäuse, Schriftrollen-Stäbe) lässt sich das Fenster ziehen.
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function()
        -- Im Spielbereich nicht, sonst verschiebt ein Klick ins Spielfeld das Fenster.
        if body:IsShown() and body:IsMouseOver() then
            return
        end
        frame:StartMoving()
    end)
    frame:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    OnTheme(function(current)
        local background, border = current.window.bg, current.window.border
        frame:SetBackdropColor(background[1], background[2], background[3], background[4])
        frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
    end)

    windowDecor.modern = CreateModernDecor()
    windowDecor.phone = CreatePhoneDecor()
    windowDecor.scroll = CreateScrollDecor()

    CreateTitleBar()

    body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", titleBar, "BOTTOMLEFT", 0, 0)
    body:SetSize(FRAME_WIDTH, BODY_HEIGHT)

    -- Dunkler Untergrund hinter den Spielen, falls das Theme selbst hell ist (Schriftrolle).
    gameBackdrop = { background = body:CreateTexture(nil, "BACKGROUND") }
    gameBackdrop.background:SetAllPoints()
    gameBackdrop.setBorder = CreateBorder(body)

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

    ApplyLayout()
    frame:Hide()
end

SetTheme = function(themeId)
    if not THEMES[themeId] then
        return
    end
    GetHubSettings().theme = themeId
    theme = THEMES[themeId]
    if not frame then
        return
    end

    for _, apply in ipairs(themeHooks) do
        apply(theme)
    end
    UpdateGameBackdrop()
    RefreshMenu()
    RefreshLeaderboard()
    ApplyLayout()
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
