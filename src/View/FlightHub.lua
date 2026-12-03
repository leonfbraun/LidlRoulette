local addonName, addonTable = ...

-- Minispiele tragen sich hier selbst ein:
-- { id, title, description, modes = { { id, title }, ... },
--   accent (optional, { r, g, b } für Karte und Buttons), monogram (optional, Buchstabe der Kachel),
--   scoreLabel (Spalte der Bestenliste, Standard "PUNKTE"), secondaryLabel (optionale zweite Spalte),
--   formatSecondary (optional, function(wert) -> Text der zweiten Spalte),
--   selectModeInGame (optional: Karte zeigt nur einen Button playLabel, das Spiel wählt den Modus
--   selbst, z. B. den Song; Start bekommt dann nil),
--   module = { Create(parent), Start(modeId), Pause(), Stop(reason), IsPaused(),
--              GetLeaderboardMode() (optional: Modus, den die Bestenliste zuerst zeigt) } }
-- Mehr Modi als Reiter in die Bestenliste passen, werden dort mit Pfeilen durchgeblättert.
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
local TURN_ON_SOUND = "Interface\\AddOns\\LidlRoulette\\src\\Media\\Sounds\\FlightGames\\TurnOn.ogg"
local TURN_OFF_SOUND = "Interface\\AddOns\\LidlRoulette\\src\\Media\\Sounds\\FlightGames\\TurnOff.ogg"
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "
local ACCENT = { 0.25, 0.58, 1 }
local LIDL_RED = { 1, 0.15, 0.15 }
local NONE = { 0, 0, 0, 0 }
local DIAMOND = math.rad(45)

local frame
local titleBar
local titleText
local minimizeButton
local menuButton
local themeButton
local body
local menuPanel
local gameContainer
local gameBackdrop
local menuEntries = {}
local menuIntros = {}           -- Abspiel-Funktionen, die beim Öffnen des Menüs laufen
local leaderboardIntros = {}
local playBodyFade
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
local leaderboardPager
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

-- 1-Pixel-Rahmen aus vier Texturen, optional nach innen versetzt; gibt eine Funktion zum Umfärben zurück.
local function CreateBorder(owner, inset)
    inset = inset or 0
    local edges = {}
    local function Edge(pointA, ax, ay, pointB, bx, by, horizontal)
        local edge = owner:CreateTexture(nil, "BORDER")
        edge:SetPoint(pointA, owner, pointA, ax * inset, ay * inset)
        edge:SetPoint(pointB, owner, pointB, bx * inset, by * inset)
        if horizontal then
            edge:SetHeight(1)
        else
            edge:SetWidth(1)
        end
        table.insert(edges, edge)
    end
    Edge("TOPLEFT", 1, -1, "TOPRIGHT", -1, -1, true)
    Edge("BOTTOMLEFT", 1, 1, "BOTTOMRIGHT", -1, 1, true)
    Edge("TOPLEFT", 1, -1, "BOTTOMLEFT", 1, 1, false)
    Edge("TOPRIGHT", -1, -1, "BOTTOMRIGHT", -1, 1, false)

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

-- Zierlinie: Raute in der Mitte, zwei kleine Rauten daneben, Linien, die nach außen auslaufen.
local function CreateOrnament(parent, width, size)
    local ornament = CreateFrame("Frame", nil, parent)
    ornament:SetSize(width, size + 4)

    local diamonds = {}
    local function Diamond(diamondSize, x)
        local texture = ornament:CreateTexture(nil, "ARTWORK")
        texture:SetSize(diamondSize, diamondSize)
        texture:SetPoint("CENTER", ornament, "CENTER", x, 0)
        texture:SetRotation(DIAMOND)
        table.insert(diamonds, texture)
    end
    Diamond(size, 0)
    Diamond(math.max(2, size / 2), -(size + 5))
    Diamond(math.max(2, size / 2), size + 5)

    local gap = size + 10
    local lineLeft = ornament:CreateTexture(nil, "ARTWORK")
    lineLeft:SetHeight(1)
    lineLeft:SetPoint("LEFT", ornament, "LEFT", 0, 0)
    lineLeft:SetPoint("RIGHT", ornament, "CENTER", -gap, 0)
    local lineRight = ornament:CreateTexture(nil, "ARTWORK")
    lineRight:SetHeight(1)
    lineRight:SetPoint("LEFT", ornament, "CENTER", gap, 0)
    lineRight:SetPoint("RIGHT", ornament, "RIGHT", 0, 0)

    -- centerColor (optional) färbt nur die mittlere Raute, z. B. in der Wachsfarbe des Spiels.
    function ornament.SetColor(color, centerColor)
        for index, texture in ipairs(diamonds) do
            local tint = (index == 1 and centerColor) or color
            texture:SetColorTexture(tint[1], tint[2], tint[3], tint[4])
        end
        ApplyGradient(lineLeft, "HORIZONTAL", RGBA(color, 0), color)
        ApplyGradient(lineRight, "HORIZONTAL", color, RGBA(color, 0))
    end

    return ornament
end

-- ---------------------------------------------------------------------------
-- Animationen
-- Alles über AnimationGroups: die Engine spielt sie ab, kein Lua pro Frame.
-- Sie laufen nur bei Ereignissen (Öffnen, Hover, Wechsel), nie dauerhaft.
-- ---------------------------------------------------------------------------

-- Einblenden, optional aus einem Versatz heraus gleitend. Gibt eine Abspiel-Funktion zurück.
local function CreateFadeIn(region, delay, duration, offsetX, offsetY)
    local group = region:CreateAnimationGroup()
    group:SetToFinalAlpha(true)

    local sliding = offsetX ~= nil or offsetY ~= nil
    if sliding then
        local prepare = group:CreateAnimation("Translation")
        prepare:SetOffset(offsetX or 0, offsetY or 0)
        prepare:SetDuration(0.001)
        prepare:SetStartDelay(delay)
        prepare:SetOrder(1)

        local slide = group:CreateAnimation("Translation")
        slide:SetOffset(-(offsetX or 0), -(offsetY or 0))
        slide:SetDuration(duration)
        slide:SetSmoothing("OUT")
        slide:SetOrder(2)
    end

    local fade = group:CreateAnimation("Alpha")
    fade:SetFromAlpha(0)
    fade:SetToAlpha(1)
    fade:SetDuration(duration)
    fade:SetSmoothing("OUT")
    if sliding then
        fade:SetOrder(2)
    else
        fade:SetStartDelay(delay)
        fade:SetOrder(1)
    end

    group:SetScript("OnFinished", function()
        region:SetAlpha(1)
    end)
    group:SetScript("OnStop", function()
        region:SetAlpha(1)
    end)

    return function()
        group:Stop()
        region:SetAlpha(0)
        group:Play()
    end
end

-- Wird von der Mitte aus "gezeichnet" (für Zierlinien).
local function CreateDrawIn(region, delay, duration)
    local group = region:CreateAnimationGroup()

    local collapse = group:CreateAnimation("Scale")
    collapse:SetScale(0.05, 1)
    collapse:SetOrigin("CENTER", 0, 0)
    collapse:SetDuration(0.001)
    collapse:SetStartDelay(delay)
    collapse:SetOrder(1)

    local expand = group:CreateAnimation("Scale")
    expand:SetScale(20, 1)
    expand:SetOrigin("CENTER", 0, 0)
    expand:SetDuration(duration)
    expand:SetSmoothing("OUT")
    expand:SetOrder(2)

    return function()
        group:Stop()
        group:Play()
    end
end

-- Kurzer Stempel-Puls (größer und zurück), z. B. für das Siegel beim Hover.
local function CreatePulse(region, amount, duration)
    local group = region:CreateAnimationGroup()

    local grow = group:CreateAnimation("Scale")
    grow:SetScale(amount, amount)
    grow:SetOrigin("CENTER", 0, 0)
    grow:SetDuration(duration * 0.4)
    grow:SetSmoothing("OUT")
    grow:SetOrder(1)

    local shrink = group:CreateAnimation("Scale")
    shrink:SetScale(1 / amount, 1 / amount)
    shrink:SetOrigin("CENTER", 0, 0)
    shrink:SetDuration(duration * 0.6)
    shrink:SetSmoothing("IN_OUT")
    shrink:SetOrder(2)

    return function()
        if not group:IsPlaying() then
            group:Play()
        end
    end
end

local function FirstLetter(text)
    return text:match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
end

-- ---------------------------------------------------------------------------
-- Themes
-- ---------------------------------------------------------------------------

-- Jede Button-Funktion liefert Hintergrund, Rahmen, Textfarbe und optional eine innere Linie
-- für style (solid | ghost) und state (normal | hover | selected).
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

-- Siegelwachs je Spiel: die Akzentfarbe wird mit Braun gemischt und abgedunkelt, damit sie
-- erdig bleibt und das Pergament nicht bunt wirkt. Ohne eigene Farbe gibt es klassisches Rot.
local WAX_RED = { 0.46, 0.11, 0.07, 1 }
local WAX_BASE = { 0.42, 0.18, 0.08 }

local function WaxColor(accent)
    if not accent or accent == ACCENT then
        return WAX_RED
    end
    return {
        (accent[1] * 0.55 + WAX_BASE[1] * 0.45) * 0.78,
        (accent[2] * 0.55 + WAX_BASE[2] * 0.45) * 0.78,
        (accent[3] * 0.55 + WAX_BASE[3] * 0.45) * 0.78,
        1,
    }
end

-- Schriftrolle: Hauptaktionen sind gestempeltes Siegelwachs in der Farbe des Spiels,
-- Nebenaktionen eingeprägte Felder.
local function ScrollButton(style, state, accent)
    local wax = WaxColor(accent)
    local parchment = { 0.97, 0.89, 0.73 }
    if state == "selected" then
        return Scale(wax, 0.85, 0.95), Scale(wax, 0.5), parchment, RGBA(Lighten(wax, 0.4), 0.6)
    elseif style == "ghost" then
        if state == "hover" then
            return { 0.45, 0.3, 0.12, 0.2 }, { 0.33, 0.19, 0.07, 0.85 }, { 0.22, 0.11, 0.04 }, { 0.33, 0.19, 0.07, 0.4 }
        end
        return { 0.45, 0.3, 0.12, 0.08 }, { 0.33, 0.19, 0.07, 0.5 }, { 0.32, 0.2, 0.09 }, { 0.33, 0.19, 0.07, 0.18 }
    elseif state == "hover" then
        return RGBA(Lighten(wax, 0.12), 0.96), Scale(wax, 0.5), { 1, 0.94, 0.8 }, RGBA(Lighten(wax, 0.45), 0.65)
    end
    return RGBA(wax, 0.94), Scale(wax, 0.55), parchment, RGBA(Lighten(wax, 0.35), 0.5)
end

local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII" }

-- Texte, die ein Theme umformulieren darf.
local DEFAULT_STRINGS = {
    eyebrow = "KAUFLAND AIRLINES",
    heading = "Langer Flug?",
    subheading = "Genieße das Kaufland-Bordentertainment",
    leaderboard = "Bestenliste",
    record = "Rekord: ",
    noRecord = "Noch kein Rekord",
    refresh = "Aktualisieren",
    empty = "Noch keine Einträge. Kaufland Kaufland",
    menu = "Menü",
}

local THEMES = {
    scroll = {
        name = "Schriftrolle",
        fonts = { body = FONT_FRIZ, heading = FONT_MORPHEUS },
        fontDelta = { body = 0, heading = 3 },
        shadow = 0,
        layout = { padX = 16, padTop = 24, padBottom = 24 },
        decor = "scroll",
        headerAlign = "CENTER",
        titleAlign = "CENTER",
        window = { bg = NONE, border = NONE },
        titleBar = { line = { { 0.4, 0.24, 0.1, 0.7 }, { 0.4, 0.24, 0.1, 0 } }, logo = "seal" },
        text = {
            primary = { 0.24, 0.14, 0.06 }, secondary = { 0.38, 0.26, 0.14 }, muted = { 0.5, 0.4, 0.27 },
            eyebrow = { 0.55, 0.15, 0.08 }, record = { 0.55, 0.15, 0.08 }, first = { 0.62, 0.45, 0.05 },
            header = { 0.42, 0.29, 0.15 }, title = { 0.24, 0.14, 0.06 },
        },
        podium = { { 0.62, 0.45, 0.05 }, { 0.4, 0.4, 0.44 }, { 0.55, 0.3, 0.12 } },
        separator = { { 0.4, 0.24, 0.1, 0.6 }, { 0.4, 0.24, 0.1, 0 } },
        ornament = { 0.45, 0.27, 0.1, 0.75 },
        card = {
            bg = { 0.45, 0.3, 0.12, 0.04 }, hoverBg = { 0.45, 0.3, 0.12, 0.1 }, radius = 0,
            hoverBorder = { 0.35, 0.2, 0.08, 0.3 }, tile = "seal", underline = { 0.45, 0.27, 0.1, 0.45 },
            ribbon = true, numerals = true,
        },
        button = ScrollButton,
        buttonRadius = 0,
        scrollbar = { track = { 0.35, 0.2, 0.08, 0.15 }, thumb = { 0.45, 0.12, 0.07, 0.7 } },
        leaderboard = { stripe = { 0.4, 0.25, 0.1, 0.07 }, highlight = { 0.6, 0.15, 0.08 } },
        gameBackdrop = {
            bg = { 0.1, 0.075, 0.05, 0.97 }, border = { 0.28, 0.16, 0.06, 1 }, inner = { 0.68, 0.52, 0.26, 0.55 },
        },
    },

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
}
local THEME_ORDER = { "scroll", "modern", "phone" }

-- Aufklappliste des Design-Buttons
THEMES.scroll.dropdown = { bg = { 0.9, 0.82, 0.64, 0.98 }, border = { 0.35, 0.2, 0.08, 0.85 }, radius = 0 }
THEMES.modern.dropdown = { bg = { 0.035, 0.042, 0.07, 0.98 }, border = { 0.18, 0.42, 0.78, 0.8 }, radius = 0 }
THEMES.phone.dropdown = { bg = { 0.13, 0.135, 0.155, 0.98 }, border = NONE, radius = 10 }

local theme = THEMES.scroll
local themeHooks = {}

local function L(key)
    return (theme.strings and theme.strings[key]) or DEFAULT_STRINGS[key]
end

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

-- Text, der je nach Theme anders lautet (siehe DEFAULT_STRINGS).
local function BindString(target, key, prefix)
    OnTheme(function()
        target:SetText((prefix or "") .. L(key))
    end)
end

local function SetColor(text, color)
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
    local background, border, text, inner = theme.button(button.style, state, button.accent)
    inner = inner or NONE
    button.surface:SetColor(background)
    button.setBorder(border[1], border[2], border[3], border[4])
    button.setInner(inner[1], inner[2], inner[3], inner[4])
    SetColor(button.label, text)
    for _, texture in ipairs(button.tinted) do
        texture:SetColorTexture(text[1], text[2], text[3], 1)
    end
end

local function CreateFlatButton(parent, width, height, style, accent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height)
    button.style = style or "solid"
    button.accent = accent or ACCENT

    button.surface = CreateSurface(button, "BACKGROUND", 0)
    button.setBorder = CreateBorder(button)
    button.setInner = CreateBorder(button, 2)
    button.shine = AddShine(button, button.style == "solid" and 0.05 or 0.03)

    button.label = CreateText(button, 11, "body")
    button.labelX = 0
    button.tinted = {}       -- Texturen (z. B. Pfeile), die die Textfarbe übernehmen
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button:SetFontString(button.label)

    button:SetScript("OnEnter", function(self)
        self.hovered = true
        UpdateFlatButton(self)
    end)
    button:SetScript("OnLeave", function(self)
        self.hovered = false
        self.label:SetPoint("CENTER", self, "CENTER", self.labelX, 0)
        UpdateFlatButton(self)
    end)
    button:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then
            self.label:SetPoint("CENTER", self, "CENTER", self.labelX + 1, -1)
        end
    end)
    button:SetScript("OnMouseUp", function(self)
        self.label:SetPoint("CENTER", self, "CENTER", self.labelX, 0)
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
    local text = "|cffe10915Kaufland|r Flugspiele"
    if view == "game" and activeGame then
        text = text .. " |cff8899aa-|r " .. activeGame.game.title
        if IsMinimized() and activeGame.game.module.IsPaused() then
            text = text .. " |cffffd100(Pause)|r"
        end
    elseif view == "leaderboard" then
        text = text .. " |cff8899aa-|r " .. L("leaderboard")
    end
    titleText:SetText(text)
end

local function UpdateGameBackdrop()
    local style = theme.gameBackdrop
    local shown = view == "game" and style ~= nil
    gameBackdrop.background:SetShown(shown)
    if shown then
        gameBackdrop.background:SetColorTexture(style.bg[1], style.bg[2], style.bg[3], style.bg[4])
        gameBackdrop.setBorder(style.border[1], style.border[2], style.border[3], style.border[4])
        local inner = style.inner or NONE
        gameBackdrop.setInner(inner[1], inner[2], inner[3], inner[4])
    else
        gameBackdrop.setBorder(0, 0, 0, 0)
        gameBackdrop.setInner(0, 0, 0, 0)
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
    local showMenuButton = view ~= "menu" and not minimized
    menuButton:SetShown(showMenuButton)
    themeButton:SetShown(not minimized)
    -- Der Titel nutzt den Platz bis zum äußersten sichtbaren Button.
    titleText:SetPoint("RIGHT", showMenuButton and menuButton or (minimized and minimizeButton or themeButton), "LEFT", -6, 0)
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
    local modes = leaderboardGame.modes
    local paged = #modes > #leaderboardTabs
    if paged then
        -- Der Modus (z. B. ein langer Songtitel) steht im Umschalter, die Überschrift bleibt kurz.
        leaderboardHeading:SetText(leaderboardGame.title)
    else
        leaderboardHeading:SetText(leaderboardGame.title .. " |cff8899aa-|r " .. GetModeTitle(leaderboardGame, leaderboardModeId))
    end
    leaderboardSubheading:SetText(guildName and ("Gilde: " .. guildName) or "Keine Gilde - nur deine eigenen Rekorde")
    leaderboardScoreHeader:SetText(leaderboardGame.scoreLabel or "PUNKTE")
    leaderboardSecondaryHeader:SetText(leaderboardGame.secondaryLabel or "")

    for index, tab in ipairs(leaderboardTabs) do
        local mode = not paged and modes[index]
        tab:SetShown(mode and true or false)
        if mode then
            tab:SetText(mode.title)
            tab:SetEnabled(mode.id ~= leaderboardModeId)
            SetButtonAccent(tab, leaderboardGame.accent)
        end
    end

    leaderboardPager:SetShown(paged)
    if paged then
        local position = 1
        for index, mode in ipairs(modes) do
            if mode.id == leaderboardModeId then
                position = index
            end
        end
        leaderboardPager.label:SetText(GetModeTitle(leaderboardGame, leaderboardModeId))
        leaderboardPager.count:SetText(position .. " / " .. #modes)
        SetButtonAccent(leaderboardPager.previous, leaderboardGame.accent)
        SetButtonAccent(leaderboardPager.next, leaderboardGame.accent)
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
            row.lines:SetText(leaderboardGame.formatSecondary and leaderboardGame.formatSecondary(entry.lines)
                or tostring(entry.lines))
            row.lines:SetShown(leaderboardGame.secondaryLabel ~= nil)
            row.score:SetText(FormatNumber(entry.score))

            local color = theme.text.primary
            if entry.isMe then
                color = theme.text.record
            elseif theme.podium and theme.podium[item.rank] then
                color = theme.podium[item.rank]
            elseif item.rank == 1 then
                color = theme.text.first
            end
            SetColor(row.name, color)
            SetColor(row.score, color)
            SetColor(row.rank, (theme.podium and theme.podium[item.rank]) or theme.text.secondary)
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
            for _, play in ipairs(leaderboardIntros) do
                play()
            end
        end)
        leaderboardTabs[index] = tab
    end

    -- Umschalter für Spiele mit mehr Modi als Reitern (z. B. ein Modus pro Song).
    leaderboardPager = CreateFrame("Frame", nil, leaderboardPanel)
    leaderboardPager:SetSize(CARD_WIDTH, 22)
    leaderboardPager:SetPoint("TOPLEFT", leaderboardPanel, "TOPLEFT", 16, -58)
    leaderboardPager:Hide()

    local function Page(step)
        local modes = leaderboardGame.modes
        local position = 1
        for index, mode in ipairs(modes) do
            if mode.id == leaderboardModeId then
                position = index
            end
        end
        leaderboardModeId = modes[(position - 1 + step) % #modes + 1].id
        PlaySound(CLICK_SOUND)
        RefreshLeaderboard()
        for _, play in ipairs(leaderboardIntros) do
            play()
        end
    end

    leaderboardPager.previous = CreateFlatButton(leaderboardPager, 28, 22, "ghost")
    leaderboardPager.previous:SetPoint("LEFT", leaderboardPager, "LEFT", 0, 0)
    leaderboardPager.previous:SetText("<")
    leaderboardPager.previous:SetScript("OnClick", function()
        Page(-1)
    end)

    leaderboardPager.next = CreateFlatButton(leaderboardPager, 28, 22, "ghost")
    leaderboardPager.next:SetPoint("RIGHT", leaderboardPager, "RIGHT", 0, 0)
    leaderboardPager.next:SetText(">")
    leaderboardPager.next:SetScript("OnClick", function()
        Page(1)
    end)

    leaderboardPager.count = CreateText(leaderboardPager, 10, "body", "secondary")
    leaderboardPager.count:SetPoint("RIGHT", leaderboardPager.next, "LEFT", -6, 0)

    leaderboardPager.label = CreateText(leaderboardPager, 12, "body", "primary")
    leaderboardPager.label:SetPoint("LEFT", leaderboardPager.previous, "RIGHT", 6, 0)
    leaderboardPager.label:SetPoint("RIGHT", leaderboardPager.count, "LEFT", -6, 0)
    leaderboardPager.label:SetWordWrap(false)

    -- Mausrad über dem Umschalter blättert ebenfalls.
    leaderboardPager:EnableMouseWheel(true)
    leaderboardPager:SetScript("OnMouseWheel", function(_, delta)
        Page(delta > 0 and -1 or 1)
    end)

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

        row.rank = Column(row, 11, "LEFT", 4, "LEFT")
        row.name = Column(row, 12, "LEFT", 34, "LEFT")
        row.name:SetWidth(170)
        row.name:SetWordWrap(false)
        row.lines = Column(row, 11, "RIGHT", -96, "RIGHT", "secondary")
        row.score = Column(row, 12, "RIGHT", -6, "RIGHT")
        leaderboardRows[index] = row
        -- Zeilen erscheinen nacheinander, wie frisch in die Chronik geschrieben.
        table.insert(leaderboardIntros, CreateFadeIn(row, (index - 1) * 0.025, 0.22, 6, 0))
    end

    leaderboardEmptyText = CreateText(leaderboardPanel, 12, "body", "muted")
    leaderboardEmptyText:SetPoint("TOP", leaderboardPanel, "TOP", 0, -150)
    BindString(leaderboardEmptyText, "empty")

    local refreshButton = CreateFlatButton(leaderboardPanel, 130, 22, "solid")
    refreshButton:SetPoint("BOTTOM", leaderboardPanel, "BOTTOM", 0, 14)
    BindString(refreshButton, "refresh")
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

-- Medaille (Gold, Silber, Bronze) mit Platzierungszahl, rechts neben dem Rekord.
local MEDAL_SIZE = 13
local MEDAL_COLORS = {
    { 1, 0.78, 0.18 },     -- Gold
    { 0.78, 0.8, 0.86 },   -- Silber
    { 0.8, 0.5, 0.25 },    -- Bronze
}

local function CreateMedal(parent, anchor)
    local medal = CreateFrame("Frame", nil, parent)
    medal:SetSize(MEDAL_SIZE, MEDAL_SIZE)
    medal:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
    medal:Hide()

    medal.rim = medal:CreateTexture(nil, "ARTWORK", nil, 1)
    medal.rim:SetTexture(CIRCLE)
    medal.rim:SetAllPoints()

    medal.face = medal:CreateTexture(nil, "ARTWORK", nil, 2)
    medal.face:SetTexture(CIRCLE)
    medal.face:SetPoint("TOPLEFT", medal, "TOPLEFT", 1.5, -1.5)
    medal.face:SetPoint("BOTTOMRIGHT", medal, "BOTTOMRIGHT", -1.5, 1.5)

    medal.shine = medal:CreateTexture(nil, "ARTWORK", nil, 3)
    medal.shine:SetTexture(CIRCLE)
    medal.shine:SetSize(5, 3)
    medal.shine:SetPoint("TOPLEFT", medal, "TOPLEFT", 3, -2.5)
    medal.shine:SetVertexColor(1, 1, 1, 0.45)

    medal.number = medal:CreateFontString(nil, "OVERLAY")
    medal.number:SetFont(FONT_FRIZ, 8, "")
    medal.number:SetPoint("CENTER", medal, "CENTER", 0.5, 0)
    medal.number:SetTextColor(0.15, 0.1, 0.02)
    medal.number:SetShadowColor(1, 1, 1, 0.35)
    medal.number:SetShadowOffset(0.5, -0.5)

    return medal
end

local function SetMedal(medal, rank)
    local color = rank and MEDAL_COLORS[rank]
    medal:SetShown(color ~= nil)
    if not color then
        return
    end
    medal.rim:SetVertexColor(color[1] * 0.62, color[2] * 0.62, color[3] * 0.62, 1)
    medal.face:SetVertexColor(color[1], color[2], color[3], 1)
    medal.number:SetText(tostring(rank))
end

local function GetOwnRank(gameId, modeId)
    for rank, entry in ipairs(addonTable.Leaderboard.GetEntries(gameId, modeId)) do
        if entry.isMe then
            return rank
        end
    end
end

-- Karte mit nur einem Spielen-Button: zählt, in wie vielen Modi man einen Rekord hat,
-- die Medaille zeigt die beste Platzierung über alle Modi.
local function RefreshSummary(entry)
    local game = entry.game
    local withRecord = 0
    local bestRank
    for _, mode in ipairs(game.modes) do
        if addonTable.Leaderboard.GetPersonalBest(game.id, mode.id) > 0 then
            withRecord = withRecord + 1
            local rank = GetOwnRank(game.id, mode.id)
            if rank and (not bestRank or rank < bestRank) then
                bestRank = rank
            end
        end
    end

    local record = entry.records[1]
    if withRecord > 0 then
        record:SetText(string.format("Rekorde: %d / %d", withRecord, #game.modes))
        SetColor(record, theme.text.record)
    else
        record:SetText(L("noRecord"))
        SetColor(record, theme.text.muted)
    end
    SetMedal(entry.medals[1], bestRank)
end

local function RefreshMenu()
    for _, entry in ipairs(menuEntries) do
        if entry.game.selectModeInGame then
            RefreshSummary(entry)
        end
        for index, mode in ipairs(entry.game.selectModeInGame and {} or entry.game.modes) do
            local best = addonTable.Leaderboard.GetPersonalBest(entry.game.id, mode.id)
            local record = entry.records[index]
            if best > 0 then
                record:SetText(L("record") .. FormatNumber(best))
                SetColor(record, theme.text.record)
                SetMedal(entry.medals[index], GetOwnRank(entry.game.id, mode.id))
            else
                record:SetText(L("noRecord"))
                SetColor(record, theme.text.muted)
                SetMedal(entry.medals[index], nil)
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
        for _, play in ipairs(menuIntros) do
            play()
        end
    elseif view == "leaderboard" then
        RefreshLeaderboard()
        for _, play in ipairs(leaderboardIntros) do
            play()
        end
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

    -- Zierlinie im Abstand unter der Karte (Schriftrolle)
    local underline = CreateOrnament(card, CARD_WIDTH - 60, 4)
    underline:SetPoint("TOP", card, "BOTTOM", 0, -1)

    -- Spielsymbol: Kachel mit Anfangsbuchstaben, neben Titel und Beschreibung.
    -- Je nach Theme eine kantige Kachel, ein App-Icon oder ein Wachssiegel mit Prägerand.
    local tile = CreateFrame("Frame", nil, card)
    tile:SetSize(TILE_SIZE, TILE_SIZE)
    tile:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -10)
    local tileGradient = tile:CreateTexture(nil, "BACKGROUND")
    tileGradient:SetAllPoints()
    ApplyGradient(tileGradient, "VERTICAL", Scale(accent, 0.18), Scale(accent, 0.38))
    local tileSurface = CreateSurface(tile, "BACKGROUND", 1)
    local sealInner = CreateSurface(tile, "BACKGROUND", 2, 3)
    sealInner:SetRadius(TILE_SIZE / 2 - 3)
    sealInner:SetColor({ 0.6, 0.16, 0.1, 1 })
    local sealShine = tile:CreateTexture(nil, "ARTWORK")
    sealShine:SetTexture(CIRCLE)
    sealShine:SetSize(9, 6)
    sealShine:SetPoint("TOPLEFT", tile, "TOPLEFT", 8, -6)
    sealShine:SetVertexColor(1, 0.75, 0.6, 0.25)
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

    -- Schriftrolle: Lesezeichen-Band in der Wachsfarbe des Spiels, oben an der Karte eingehängt,
    -- mit spitzem Ende. Beim Hover hängt es ein Stück weiter heraus.
    local wax = WaxColor(game.accent)
    local ribbon = CreateFrame("Frame", nil, card)
    ribbon:SetSize(9, 18)
    ribbon:SetPoint("TOPRIGHT", card, "TOPRIGHT", -22, 0)
    local ribbonBody = ribbon:CreateTexture(nil, "ARTWORK")
    ribbonBody:SetAllPoints()
    ApplyGradient(ribbonBody, "HORIZONTAL", RGBA(Lighten(wax, 0.1), 1), Scale(wax, 0.75))
    local ribbonFold = ribbon:CreateTexture(nil, "ARTWORK", nil, 1)
    ribbonFold:SetHeight(2)
    ribbonFold:SetPoint("TOPLEFT", ribbon, "TOPLEFT", 0, 0)
    ribbonFold:SetPoint("TOPRIGHT", ribbon, "TOPRIGHT", 0, 0)
    ribbonFold:SetColorTexture(wax[1] * 0.55, wax[2] * 0.55, wax[3] * 0.55, 1)
    local ribbonTip = ribbon:CreateTexture(nil, "ARTWORK")
    ribbonTip:SetSize(6.4, 6.4)
    ribbonTip:SetPoint("CENTER", ribbon, "BOTTOM", 0, 0)
    ribbonTip:SetRotation(DIAMOND)
    ribbonTip:SetColorTexture(wax[1] * 0.88, wax[2] * 0.88, wax[3] * 0.88, 1)

    -- Römische Kapitelnummer neben dem Band
    local numeral = CreateText(card, 12, "heading", "header")
    numeral:SetPoint("TOPRIGHT", ribbon, "TOPLEFT", -8, -9)
    numeral:SetText(ROMAN[index] or tostring(index))

    local entry = { game = game, records = {}, medals = {} }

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
        ribbon:SetHeight(hovered and 25 or 18)
    end

    -- Karten gleiten beim Öffnen des Menüs nacheinander herein; das Symbol stempelt beim Hover.
    table.insert(menuIntros, CreateFadeIn(card, 0.08 + (index - 1) * 0.05, 0.3, 12, 0))
    local playStamp = CreatePulse(tile, 1.14, 0.24)

    -- Hover ohne OnUpdate: Karte und ihre Buttons prüfen beim Betreten/Verlassen, ob die Maus noch drauf ist.
    local function UpdateHover()
        local hovered = card:IsMouseOver()
        if hovered ~= entry.hovered then
            entry.hovered = hovered
            ApplyHoverStyle()
            if hovered then
                playStamp()
            end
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

    -- Wählt das Spiel den Modus selbst (z. B. den Song), gibt es nur einen Button.
    local cardModes = game.modes
    if game.selectModeInGame then
        cardModes = { { title = game.playLabel or "Spielen" } }
    end

    for modeIndex, mode in ipairs(cardModes) do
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
        entry.medals[modeIndex] = CreateMedal(card, record)
    end

    local leaderboardButton = AddButton(CreateFlatButton(card, LEADERBOARD_BUTTON_WIDTH, 22, "ghost"))
    leaderboardButton:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -12, 18)
    BindString(leaderboardButton, "leaderboard")
    leaderboardButton:SetScript("OnClick", function()
        PlaySound(CLICK_SOUND)
        ShowLeaderboard(game, game.module.GetLeaderboardMode and game.module.GetLeaderboardMode())
    end)

    OnTheme(function(current)
        local style = current.card
        background:SetRadius(style.radius)
        glow:SetShown(style.glow == true)
        bar:SetShown(style.bar == true)
        underline:SetShown(style.underline ~= nil)
        if style.underline then
            underline.SetColor(style.underline, RGBA(wax, 0.8))
        end
        ribbon:SetShown(style.ribbon == true)
        numeral:SetShown(style.numerals == true)
        -- Platz für Band und Kapitelnummer lassen
        description:SetWidth(CARD_WIDTH - TILE_SIZE - (style.ribbon and 84 or 38))

        local tileStyle = style.tile
        tileGradient:SetShown(tileStyle == "modern")
        tileSurface:SetShown(tileStyle == "app" or tileStyle == "seal")
        sealInner:SetShown(tileStyle == "seal")
        sealShine:SetShown(tileStyle == "seal")
        if tileStyle == "modern" then
            setTileBorder(accent[1] * 0.7, accent[2] * 0.7, accent[3] * 0.7, 0.7)
            SetColor(letter, Lighten(accent, 0.55))
        elseif tileStyle == "app" then
            setTileBorder(0, 0, 0, 0)
            tileSurface:SetRadius(8)
            tileSurface:SetColor(Scale(accent, 0.75))
            SetColor(letter, { 1, 1, 1 })
        elseif tileStyle == "seal" then
            setTileBorder(0, 0, 0, 0)
            tileSurface:SetRadius(TILE_SIZE / 2)
            tileSurface:SetColor(Scale(wax, 0.8))
            sealInner:SetColor(Lighten(wax, 0.1))
            SetColor(letter, { 0.98, 0.86, 0.66 })
        end
        ApplyHoverStyle()
    end)

    table.insert(menuEntries, entry)
end

local function CreateMenu()
    menuPanel = CreateFrame("Frame", nil, body)
    menuPanel:SetAllPoints()

    local games = addonTable.FlightGames

    -- Kopfbereich: links ausgerichtet oder (Schriftrolle) zentriert mit Zierlinie.
    local eyebrow = CreateText(menuPanel, 9, "body", "eyebrow")
    BindString(eyebrow, "eyebrow")

    local heading = CreateText(menuPanel, 19, "heading", "primary")
    BindString(heading, "heading")

    local subheading = CreateText(menuPanel, 11, "body", "secondary")
    BindString(subheading, "subheading")

    local separator = menuPanel:CreateTexture(nil, "ARTWORK")
    separator:SetHeight(1)
    separator:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 16, -(MENU_LIST_TOP - 9))
    separator:SetPoint("TOPRIGHT", menuPanel, "TOPRIGHT", -16, -(MENU_LIST_TOP - 9))

    local ornament = CreateOrnament(menuPanel, CARD_WIDTH - 40, 6)
    ornament:SetPoint("TOP", subheading, "BOTTOM", 0, -2)

    -- Kopf blendet ein, die Zierlinie wird von der Mitte aus gezogen.
    table.insert(menuIntros, CreateFadeIn(eyebrow, 0, 0.3))
    table.insert(menuIntros, CreateFadeIn(heading, 0.05, 0.35, 0, -6))
    table.insert(menuIntros, CreateFadeIn(subheading, 0.12, 0.35))
    table.insert(menuIntros, CreateDrawIn(ornament, 0.15, 0.5))

    OnTheme(function(current)
        local centered = current.headerAlign == "CENTER"
        eyebrow:ClearAllPoints()
        heading:ClearAllPoints()
        subheading:ClearAllPoints()
        if centered then
            eyebrow:SetPoint("TOP", menuPanel, "TOP", 0, -10)
            heading:SetPoint("TOP", eyebrow, "BOTTOM", 0, -3)
            subheading:SetPoint("TOP", heading, "BOTTOM", 0, -2)
        else
            eyebrow:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 18, -14)
            heading:SetPoint("TOPLEFT", eyebrow, "BOTTOMLEFT", 0, -4)
            subheading:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -4)
        end

        ornament:SetShown(current.ornament ~= nil)
        separator:SetShown(current.ornament == nil)
        if current.ornament then
            ornament.SetColor(current.ornament)
        end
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

    -- Platz für die Zierlinie unter der letzten Karte
    local viewportHeight = BODY_HEIGHT - MENU_LIST_TOP - MENU_LIST_BOTTOM
    local contentHeight = #games * (ENTRY_HEIGHT + ENTRY_SPACING)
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

-- Pergament zwischen zwei Holzstäben. Alles statisch: ausgefranste Ränder, gealterte Ecken,
-- Flecken und die Rundung, wo das Papier um die Stäbe läuft.
local function CreateScrollDecor()
    local always = {}       -- auch in der eingerollten (minimierten) Rolle
    local fullOnly = {}     -- nur ausgerollt
    local edgeSegments = {}
    local function Add(region, full)
        table.insert(full and fullOnly or always, region)
        return region
    end

    -- Feste Zufallsfolge, damit die Ränder bei jedem Laden gleich aussehen.
    local seed = 20240
    local function Random()
        seed = (seed * 16807) % 2147483647
        return seed / 2147483647
    end

    local paperColor = { 0.87, 0.78, 0.6 }
    local inkBrown = { 0.42, 0.26, 0.1 }

    local paper = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -7))
    paper:SetPoint("TOPLEFT", frame, "TOPLEFT", 11, -12)
    paper:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -11, 12)
    paper:SetColorTexture(paperColor[1], paperColor[2], paperColor[3], 1)

    -- Leichter Farbverlauf: oben etwas heller, unten wärmer.
    local tint = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -6))
    tint:SetAllPoints(paper)
    ApplyGradient(tint, "VERTICAL", { 0.7, 0.5, 0.25, 0.12 }, { 1, 0.97, 0.88, 0.12 })

    -- Ausgefranste Ränder: unregelmäßige Papierstücke, die links und rechts über die Kante ragen.
    local maxPaperHeight = TITLE_HEIGHT + BODY_HEIGHT + 24
    for _, side in ipairs({ "LEFT", "RIGHT" }) do
        local y = 3
        while y < maxPaperHeight - 6 do
            local height = 3 + math.floor(Random() * 9)
            local width = 1 + math.floor(Random() * 4)
            local shade = 0.9 + Random() * 0.1
            local segment = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
            segment:SetSize(width, height)
            if side == "LEFT" then
                segment:SetPoint("TOPRIGHT", paper, "TOPLEFT", 0, -y)
            else
                segment:SetPoint("TOPLEFT", paper, "TOPRIGHT", 0, -y)
            end
            segment:SetColorTexture(0.72 * shade, 0.6 * shade, 0.42 * shade, 1)
            table.insert(edgeSegments, { texture = segment, bottom = y + height })
            y = y + height
        end
    end

    -- Nachgedunkelte Kanten
    local edgeColor = { 0.45, 0.3, 0.13 }
    local leftEdge = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -5))
    leftEdge:SetPoint("TOPLEFT", paper, "TOPLEFT")
    leftEdge:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT")
    leftEdge:SetWidth(30)
    ApplyGradient(leftEdge, "HORIZONTAL", RGBA(edgeColor, 0.42), RGBA(edgeColor, 0))

    local rightEdge = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -5))
    rightEdge:SetPoint("TOPRIGHT", paper, "TOPRIGHT")
    rightEdge:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT")
    rightEdge:SetWidth(30)
    ApplyGradient(rightEdge, "HORIZONTAL", RGBA(edgeColor, 0), RGBA(edgeColor, 0.42))

    -- Gealterte Ecken: gestapelte Viertelkreise ergeben einen weichen Verlauf.
    for _, corner in ipairs({
        { "TOPLEFT", 0.5, 1, 0.5, 1 }, { "TOPRIGHT", 0, 0.5, 0.5, 1 },
        { "BOTTOMLEFT", 0.5, 1, 0, 0.5 }, { "BOTTOMRIGHT", 0, 0.5, 0, 0.5 },
    }) do
        for _, radius in ipairs({ 110, 75, 45, 22 }) do
            local texture = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -5), true)
            texture:SetTexture(CIRCLE)
            texture:SetTexCoord(corner[2], corner[3], corner[4], corner[5])
            texture:SetSize(radius, radius)
            texture:SetPoint(corner[1], paper, corner[1])
            texture:SetVertexColor(0.4, 0.24, 0.08, 0.06)
        end
    end

    -- Ein paar Flecken auf dem Pergament
    for _, stain in ipairs({ { 238, 150, 74 }, { 30, 330, 96 }, { 275, 440, 52 }, { 120, 236, 34 } }) do
        for _, part in ipairs({ { 0, 0, 1, 0.045 }, { 0.18, 0.22, 0.55, 0.05 } }) do
            local size = stain[3] * part[3]
            local texture = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -4), true)
            texture:SetTexture(CIRCLE)
            texture:SetSize(size, size * 0.85)
            texture:SetPoint("TOPLEFT", paper, "TOPLEFT", stain[1] + stain[3] * part[1], -(stain[2] + stain[3] * part[2]))
            texture:SetVertexColor(0.5, 0.32, 0.1, part[4])
        end
    end

    -- Wo das Papier um die Stäbe läuft: heller Wulst, darunter Schatten.
    local curlTop = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -3))
    curlTop:SetPoint("TOPLEFT", paper, "TOPLEFT", 0, -9)
    curlTop:SetPoint("TOPRIGHT", paper, "TOPRIGHT", 0, -9)
    curlTop:SetHeight(5)
    ApplyGradient(curlTop, "VERTICAL", { 0.74, 0.62, 0.42, 1 }, { 0.97, 0.91, 0.78, 1 })

    local curlBottom = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -3))
    curlBottom:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT", 0, 9)
    curlBottom:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT", 0, 9)
    curlBottom:SetHeight(5)
    ApplyGradient(curlBottom, "VERTICAL", { 0.97, 0.91, 0.78, 1 }, { 0.74, 0.62, 0.42, 1 })

    local shadowColor = { 0.3, 0.18, 0.07 }
    local topShadow = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -3), true)
    topShadow:SetPoint("TOPLEFT", paper, "TOPLEFT", 0, -14)
    topShadow:SetPoint("TOPRIGHT", paper, "TOPRIGHT", 0, -14)
    topShadow:SetHeight(14)
    ApplyGradient(topShadow, "VERTICAL", RGBA(shadowColor, 0), RGBA(shadowColor, 0.35))

    local bottomShadow = Add(frame:CreateTexture(nil, "BACKGROUND", nil, -3), true)
    bottomShadow:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT", 0, 14)
    bottomShadow:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT", 0, 14)
    bottomShadow:SetHeight(14)
    ApplyGradient(bottomShadow, "VERTICAL", RGBA(shadowColor, 0.35), RGBA(shadowColor, 0))

    -- Holzstäbe mit Maserung, Messingringen und gedrechselten Knäufen.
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

        for _, grain in ipairs({ { -4, 0.18 }, { -7, 0.12 }, { -12, 0.2 }, { -15, 0.15 } }) do
            local line = rod:CreateTexture(nil, "ARTWORK", nil, 1)
            line:SetHeight(1)
            line:SetPoint("TOPLEFT", rod, "TOPLEFT", 16, grain[1])
            line:SetPoint("TOPRIGHT", rod, "TOPRIGHT", -16, grain[1])
            ApplyGradient(line, "HORIZONTAL", { 0.2, 0.1, 0.03, 0 }, { 0.2, 0.1, 0.03, grain[2] })
        end

        for _, side in ipairs({ "LEFT", "RIGHT" }) do
            local direction = side == "LEFT" and 1 or -1
            for _, ring in ipairs({ 9, 14 }) do
                local band = rod:CreateTexture(nil, "ARTWORK", nil, 2)
                band:SetSize(ring == 9 and 3 or 2, 18)
                band:SetPoint(side, rod, side, direction * ring, 0)
                ApplyGradient(band, "VERTICAL", { 0.42, 0.3, 0.08, 1 }, { 0.92, 0.78, 0.42, 1 })
            end

            local knob = CreateFrame("Frame", nil, rod)
            knob:SetSize(12, 24)
            knob:SetPoint(side, rod, side, -direction * 7, 0)
            local outer = CreateSurface(knob, "ARTWORK", 0, 0)
            outer:SetRadius(6)
            outer:SetColor({ 0.28, 0.16, 0.06, 1 })
            local inner = CreateSurface(knob, "ARTWORK", 1, 2)
            inner:SetRadius(4)
            inner:SetColor({ 0.6, 0.43, 0.19, 1 })
            local highlight = knob:CreateTexture(nil, "OVERLAY")
            highlight:SetSize(3, 9)
            highlight:SetPoint("TOPLEFT", knob, "TOPLEFT", 4, -5)
            highlight:SetColorTexture(1, 0.9, 0.65, 0.35)
        end
    end
    CreateRod("TOP")
    CreateRod("BOTTOM")

    -- Kleine Zierlinie über dem unteren Stab
    local footerOrnament = Add(CreateOrnament(frame, 160, 4), true)
    footerOrnament:SetPoint("BOTTOM", frame, "BOTTOM", 0, 26)
    footerOrnament.SetColor(RGBA(inkBrown, 0.35))
    footerOrnament:SetFrameLevel(frame:GetFrameLevel() + 3)

    return {
        SetActive = function(active, minimized)
            for _, region in ipairs(always) do
                region:SetShown(active)
            end
            for _, region in ipairs(fullOnly) do
                region:SetShown(active and not minimized)
            end
            local paperHeight = frame:GetHeight() - 24
            for _, segment in ipairs(edgeSegments) do
                segment.texture:SetShown(active and segment.bottom <= paperHeight)
            end
        end,
    }
end

local SetTheme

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
    local logoInner = CreateSurface(logo, "BACKGROUND", 2, 2)
    logoInner:SetRadius(7)
    logoInner:SetColor({ 0.6, 0.16, 0.1, 1 })
    local setLogoBorder = CreateBorder(logo)
    local logoDot = logo:CreateTexture(nil, "OVERLAY")
    logoDot:SetSize(4, 4)
    logoDot:SetPoint("TOPRIGHT", logo, "TOPRIGHT", -2, -2)
    logoDot:SetColorTexture(LIDL_RED[1], LIDL_RED[2], LIDL_RED[3], 1)
    local logoLetter = CreateText(logo, 12, "heading")
    logoLetter:SetPoint("CENTER", logo, "CENTER", 0, 0)
    logoLetter:SetText("L")

    -- Schließen beendet ein laufendes Spiel (Ergebnis wird wie beim Beenden gespeichert).
    -- Im Flug lässt sich das Fenster mit /lidl flug wieder öffnen.
    local closeButton = CreateFlatButton(titleBar, 22, 18, "ghost")
    closeButton:SetPoint("RIGHT", titleBar, "RIGHT", -6, 0)
    closeButton:SetText("x")
    closeButton:SetScript("OnClick", function()
        FlightHubUi.Close("closed")
    end)

    minimizeButton = CreateFlatButton(titleBar, 22, 18, "ghost")
    minimizeButton:SetPoint("RIGHT", closeButton, "LEFT", -4, 0)
    minimizeButton:SetScript("OnClick", function()
        FlightHubUi.SetMinimized(not IsMinimized())
    end)

    -- Fester Platz direkt neben dem Minimieren-Button, in jeder Ansicht sichtbar.
    -- Klappt eine Liste der Designs auf.
    themeButton = CreateFlatButton(titleBar, 66, 18, "ghost")
    themeButton:SetPoint("RIGHT", minimizeButton, "LEFT", -4, 0)
    themeButton:SetText("Design")
    themeButton.labelX = -5
    themeButton.label:SetPoint("CENTER", themeButton, "CENTER", themeButton.labelX, 0)
    -- Pfeil nach unten aus zwei schrägen Strichen
    for _, stroke in ipairs({ { -1.5, -DIAMOND }, { 1.5, DIAMOND } }) do
        local line = themeButton:CreateTexture(nil, "OVERLAY")
        line:SetSize(5, 1)
        line:SetPoint("CENTER", themeButton, "RIGHT", -10 + stroke[1], -1)
        line:SetRotation(stroke[2])
        table.insert(themeButton.tinted, line)
    end
    UpdateFlatButton(themeButton)

    -- Unsichtbare Fläche über dem ganzen Bildschirm: ein Klick daneben schließt die Liste.
    local clickCatcher = CreateFrame("Frame", nil, UIParent)
    clickCatcher:SetAllPoints(UIParent)
    clickCatcher:SetFrameStrata("DIALOG")
    clickCatcher:EnableMouse(true)
    clickCatcher:Hide()

    local dropdown = CreateFrame("Frame", nil, frame)
    dropdown:SetFrameStrata("DIALOG")
    dropdown:SetFrameLevel(clickCatcher:GetFrameLevel() + 10)
    dropdown:SetPoint("TOPRIGHT", themeButton, "BOTTOMRIGHT", 0, -4)
    dropdown:EnableMouse(true)
    dropdown:Hide()
    local dropdownSurface = CreateSurface(dropdown, "BACKGROUND", 0)
    local setDropdownBorder = CreateBorder(dropdown)

    local entryWidth, entryHeight, padding = 116, 20, 4
    dropdown:SetSize(entryWidth + 2 * padding, #THEME_ORDER * (entryHeight + 2) - 2 + 2 * padding)
    local dropdownEntries = {}
    for index, id in ipairs(THEME_ORDER) do
        local entry = CreateFlatButton(dropdown, entryWidth, entryHeight, "ghost")
        entry:SetPoint("TOPLEFT", dropdown, "TOPLEFT", padding, -padding - (index - 1) * (entryHeight + 2))
        entry:SetText(THEMES[id].name)
        entry:SetScript("OnClick", function()
            PlaySound(CLICK_SOUND)
            dropdown:Hide()
            SetTheme(id)
        end)
        dropdownEntries[id] = entry
    end

    -- Das aktive Design erscheint als ausgewählt und ist nicht klickbar.
    local function RefreshDropdown()
        for id, entry in pairs(dropdownEntries) do
            entry:SetEnabled(THEMES[id] ~= theme)
        end
    end
    OnTheme(function(current)
        local style = current.dropdown
        dropdownSurface:SetRadius(style.radius)
        dropdownSurface:SetColor(style.bg)
        setDropdownBorder(style.border[1], style.border[2], style.border[3], style.border[4])
        RefreshDropdown()
    end)

    local playDropdownIn = CreateFadeIn(dropdown, 0, 0.15, 0, 6)
    dropdown:SetScript("OnShow", function()
        clickCatcher:Show()
        RefreshDropdown()
        playDropdownIn()
    end)
    dropdown:SetScript("OnHide", function()
        clickCatcher:Hide()
    end)
    clickCatcher:SetScript("OnMouseDown", function()
        dropdown:Hide()
    end)
    themeButton:SetScript("OnClick", function()
        PlaySound(CLICK_SOUND)
        dropdown:SetShown(not dropdown:IsShown())
    end)

    -- Zurück-Button links daneben, nur außerhalb des Menüs sichtbar.
    menuButton = CreateFlatButton(titleBar, 56, 18, "ghost")
    menuButton:SetPoint("RIGHT", themeButton, "LEFT", -4, 0)
    BindString(menuButton, "menu")
    menuButton:SetScript("OnClick", function()
        StopActiveGame("menu")
        ShowView("menu")
    end)

    titleText = CreateText(titleBar, 12, "body", "title")
    titleText:SetPoint("LEFT", logo, "RIGHT", 7, 0)
    titleText:SetWordWrap(false)

    OnTheme(function(current)
        local style = current.titleBar
        titleGradient:SetShown(style.gradient ~= nil)
        if style.gradient then
            ApplyGradient(titleGradient, "HORIZONTAL", style.gradient[1], style.gradient[2])
        end
        ApplyGradient(titleLine, "HORIZONTAL", style.line[1], style.line[2])
        titleText:SetJustifyH(current.titleAlign or "LEFT")

        local logoStyle = style.logo
        logoGradient:SetShown(logoStyle == "modern")
        logoSurface:SetShown(logoStyle == "phone" or logoStyle == "seal")
        logoInner:SetShown(logoStyle == "seal")
        logoDot:SetShown(logoStyle ~= "seal")
        if logoStyle == "modern" then
            setLogoBorder(0.45, 0.65, 0.95, 0.7)
            SetColor(logoLetter, { 1, 1, 1 })
        elseif logoStyle == "phone" then
            setLogoBorder(0, 0, 0, 0)
            logoSurface:SetRadius(5)
            logoSurface:SetColor({ 0.15, 0.4, 0.8, 1 })
            SetColor(logoLetter, { 1, 1, 1 })
        elseif logoStyle == "seal" then
            setLogoBorder(0, 0, 0, 0)
            logoSurface:SetRadius(9)
            logoSurface:SetColor({ 0.4, 0.08, 0.05, 1 })
            SetColor(logoLetter, { 0.98, 0.86, 0.66 })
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

    -- Dunkler Untergrund mit Bilderrahmen hinter den Spielen, falls das Theme selbst hell ist (Schriftrolle).
    gameBackdrop = { background = body:CreateTexture(nil, "BACKGROUND") }
    gameBackdrop.background:SetAllPoints()
    gameBackdrop.setBorder = CreateBorder(body)
    gameBackdrop.setInner = CreateBorder(body, 3)

    gameContainer = CreateFrame("Frame", nil, body)
    gameContainer:SetAllPoints()
    gameContainer:Hide()

    -- Inhalt blendet beim Design-Wechsel und beim Ausrollen sanft ein.
    playBodyFade = CreateFadeIn(body, 0, 0.3)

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
    playBodyFade()
end

-- ---------------------------------------------------------------------------
-- Schnittstelle
-- ---------------------------------------------------------------------------

function FlightHubUi.SetMinimized(minimized)
    local wasMinimized = IsMinimized()
    GetHubSettings().minimized = minimized and true or false
    if not frame then
        return
    end
    if minimized and activeGame then
        activeGame.game.module.Pause()
    end
    ApplyLayout()
    if wasMinimized and not minimized and frame:IsShown() then
        playBodyFade()
    end
end

function FlightHubUi.Open(isTest)
    Initialize()
    testMode = isTest and true or false
    if frame:IsShown() then
        return
    end

    ShowView("menu")
    frame:Show()
    PlaySoundFile(TURN_ON_SOUND, "SFX")
end

function FlightHubUi.Close(reason)
    if not frame then
        return
    end
    StopActiveGame(reason)
    testMode = false
    if frame:IsShown() then
        PlaySoundFile(TURN_OFF_SOUND, "SFX")
    end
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
