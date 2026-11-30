local addonName, addonTable = ...

-- Gnome-Jump: Ein Gnom springt automatisch von Plattform zu Plattform immer höher.
-- Seitlich steuern, nicht abstürzen. Je höher, desto größer die Abstände und desto
-- mehr bewegliche, zerbrechliche und verschwindende Plattformen.
local GnomeJump = {}
addonTable.GnomeJumpGame = GnomeJump

local GAME_ID = "gnomejump"

-- Spielfeld (Pixel, y nach oben)
local FIELD_WIDTH = 348
local FIELD_HEIGHT = 446
local FIELD_BORDER = 2
local CAMERA_FOLLOW = 0.45      -- über 45 % der Feldhöhe scrollt die Welt mit
local PIXELS_PER_METER = 10

-- Physik
local GRAVITY = 1500
local JUMP_SPEED = 760          -- Sprunghöhe ca. 190 px
local SPRING_SPEED = 1250       -- Sprunghöhe ca. 520 px
local MOVE_SPEED = 270
local MOVE_RESPONSE = 14        -- wie schnell die Seitwärtsbewegung der Taste folgt
local MAX_FRAME_SECONDS = 1 / 30

-- Plattformen
local PLATFORM_WIDTH = 58
local PLATFORM_HEIGHT = 12
local MIN_GAP = 48
local MAX_GAP = 150             -- muss unter der Sprunghöhe bleiben
local MAX_DIFFICULTY_HEIGHT = 30000
local SPRING_CHANCE = 0.07
local SPRING_WIDTH = 12
local PLATFORM_COLORS = {
    normal = { 0.45, 0.78, 0.35 },
    moving = { 0.3, 0.6, 1.0 },
    vanish = { 0.92, 0.92, 0.95 },
    breaking = { 0.62, 0.42, 0.22 },
}

-- Gnom
local GNOME_WIDTH = 28
local GNOME_HEIGHT = 44
local FOOT_HALF_WIDTH = 9
local BOOST_FLAME_SECONDS = 0.6

-- Darstellung
local CLOUD_COUNT = 7
local STAR_COUNT = 36
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local SPRING_SOUND = "Interface\\AddOns\\LidlRoulette\\src\\Media\\Sounds\\OSU\\OsuHitSound.ogg"
local RECORD_SOUND = 888
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

local KEY_ACTIONS = {
    LEFT = "left", A = "left",
    RIGHT = "right", D = "right",
    P = "pause", ESCAPE = "pause",
}

-- Darstellung
local root
local field
local world
local sky
local gnome
local overlay
local overlayTitle
local overlayText
local overlayButton
local heightText
local recordText
local hintText
local platformViews = {}
local clouds = {}
local stars = {}

-- Zustand
local state = "idle"            -- idle | running | paused | over
local player = { x = 0, y = 0, vx = 0, vy = 0 }
local facing = 1
local platforms = {}
local nextPlatformY = 0
local cameraY = 0
local maxHeight = 0
local score = 0
local shownScore
local boostTimer = 0
local heldKeys = {}
local keyboardEnabled = false
local resultSaved = false

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function Lerp(from, to, t)
    return from + (to - from) * t
end

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

local function GetHighscore()
    return addonTable.Leaderboard.GetPersonalBest(GAME_ID, "normal")
end

local function SaveResult()
    if resultSaved then
        return false
    end
    resultSaved = true
    return addonTable.Leaderboard.SubmitScore(GAME_ID, "normal", score, 0)
end

local function HasHeld(action)
    for _, heldAction in pairs(heldKeys) do
        if heldAction == action then
            return true
        end
    end
    return false
end

local function ClearHeldKeys()
    wipe(heldKeys)
end

-- ---------------------------------------------------------------------------
-- Plattformen
-- ---------------------------------------------------------------------------

local function GetDifficulty(y)
    return math.min(1, math.max(0, y / MAX_DIFFICULTY_HEIGHT))
end

local function RandomPlatformX()
    return PLATFORM_WIDTH / 2 + math.random() * (FIELD_WIDTH - PLATFORM_WIDTH)
end

-- y ist die Oberkante der Plattform.
local function AddPlatform(kind, x, y)
    local platform = { kind = kind, x = x, y = y, alive = true, alpha = 1 }
    if kind == "moving" then
        platform.dir = math.random() < 0.5 and -1 or 1
        platform.speed = Lerp(60, 150, GetDifficulty(y))
    end
    table.insert(platforms, platform)
    return platform
end

-- Erreichbare Plattformen liegen nie weiter auseinander als MAX_GAP. Zerbrechliche
-- Plattformen sind nur Köder dazwischen und werden nie für den Weg nach oben gebraucht.
local function GeneratePlatforms(upToY)
    while nextPlatformY < upToY do
        local difficulty = GetDifficulty(nextPlatformY)
        local gap = Lerp(MIN_GAP, MAX_GAP, difficulty) * (0.75 + math.random() * 0.25)
        local y = nextPlatformY + gap

        local kind = "normal"
        local movingChance = Lerp(0.03, 0.35, difficulty)
        local vanishChance = Lerp(0, 0.2, difficulty)
        local roll = math.random()
        if roll < movingChance then
            kind = "moving"
        elseif roll < movingChance + vanishChance then
            kind = "vanish"
        end

        local platform = AddPlatform(kind, RandomPlatformX(), y)
        if kind ~= "vanish" and math.random() < SPRING_CHANCE then
            platform.springOffset = (math.random() - 0.5) * (PLATFORM_WIDTH - SPRING_WIDTH)
        end

        if math.random() < Lerp(0.1, 0.45, difficulty) then
            AddPlatform("breaking", RandomPlatformX(), nextPlatformY + gap * (0.3 + math.random() * 0.4))
        end

        nextPlatformY = y
    end
end

local function RemovePassedPlatforms()
    local limit = cameraY - 80
    for index = #platforms, 1, -1 do
        if platforms[index].y < limit then
            table.remove(platforms, index)
        end
    end
end

-- ---------------------------------------------------------------------------
-- Spiellogik
-- ---------------------------------------------------------------------------

local FinishRound

local function SetFacing(direction)
    if direction == facing then
        return
    end
    facing = direction
    for _, part in ipairs(gnome.facingParts) do
        local x = facing > 0 and part.x or GNOME_WIDTH - part.x - part.width
        part.texture:SetPoint("BOTTOMLEFT", gnome, "BOTTOMLEFT", x, part.y)
    end
end

local function LandOn(platform)
    player.y = platform.y
    local onSpring = platform.springOffset
        and math.abs(player.x - (platform.x + platform.springOffset)) <= SPRING_WIDTH / 2 + FOOT_HALF_WIDTH
    if onSpring then
        player.vy = SPRING_SPEED
        platform.springUsed = true
        boostTimer = BOOST_FLAME_SECONDS
        PlaySoundFile(SPRING_SOUND, "SFX")
    else
        player.vy = JUMP_SPEED
    end

    if platform.kind == "vanish" then
        platform.alive = false
        platform.fading = true
    end
end

local function UpdatePlatforms(elapsed)
    for _, platform in ipairs(platforms) do
        if platform.kind == "moving" and platform.alive then
            platform.x = platform.x + platform.dir * platform.speed * elapsed
            local half = PLATFORM_WIDTH / 2
            if platform.x < half then
                platform.x = half
                platform.dir = 1
            elseif platform.x > FIELD_WIDTH - half then
                platform.x = FIELD_WIDTH - half
                platform.dir = -1
            end
        elseif platform.fading then
            platform.alpha = platform.alpha - elapsed * 3
            if platform.broken then
                platform.fallSpeed = platform.fallSpeed + GRAVITY * elapsed
                platform.y = platform.y - platform.fallSpeed * elapsed
            end
        end
    end
end

local function UpdateGame(elapsed)
    -- Seitwärts: sanft beschleunigen, am Rand auf der anderen Seite wieder herauskommen.
    local direction = (HasHeld("left") and -1 or 0) + (HasHeld("right") and 1 or 0)
    if direction ~= 0 then
        SetFacing(direction)
    end
    player.vx = player.vx + (direction * MOVE_SPEED - player.vx) * math.min(1, elapsed * MOVE_RESPONSE)
    player.x = player.x + player.vx * elapsed
    if player.x < 0 then
        player.x = player.x + FIELD_WIDTH
    elseif player.x >= FIELD_WIDTH then
        player.x = player.x - FIELD_WIDTH
    end

    UpdatePlatforms(elapsed)

    local previousY = player.y
    player.vy = player.vy - GRAVITY * elapsed
    player.y = player.y + player.vy * elapsed

    -- Nur beim Fallen landen. Vorherige und neue Position werden verglichen, damit der
    -- Gnom auch bei hoher Geschwindigkeit nicht durch eine Plattform rutscht.
    if player.vy < 0 then
        for _, platform in ipairs(platforms) do
            if platform.alive and previousY >= platform.y and player.y <= platform.y
                and math.abs(player.x - platform.x) <= PLATFORM_WIDTH / 2 + FOOT_HALF_WIDTH then
                if platform.kind == "breaking" then
                    platform.alive = false
                    platform.fading = true
                    platform.broken = true
                    platform.fallSpeed = 0
                else
                    LandOn(platform)
                    break
                end
            end
        end
    end

    boostTimer = math.max(0, boostTimer - elapsed)

    if player.y > maxHeight then
        maxHeight = player.y
        score = math.floor(maxHeight / PIXELS_PER_METER)
    end
    cameraY = math.max(cameraY, player.y - FIELD_HEIGHT * CAMERA_FOLLOW)

    GeneratePlatforms(cameraY + FIELD_HEIGHT + 200)
    RemovePassedPlatforms()

    if player.y + GNOME_HEIGHT < cameraY then
        FinishRound()
    end
end

-- ---------------------------------------------------------------------------
-- Darstellung
-- ---------------------------------------------------------------------------

local function CreateText(parent, size)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, "OUTLINE")
    text:SetTextColor(1, 1, 1)
    return text
end

local function CreateGnome(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(GNOME_WIDTH, GNOME_HEIGHT)
    frame.facingParts = {}

    local function Part(red, green, blue, width, height, x, y, sublevel, followsFacing)
        local texture = frame:CreateTexture(nil, "ARTWORK", nil, sublevel or 0)
        texture:SetColorTexture(red, green, blue, 1)
        texture:SetSize(width, height)
        texture:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, y)
        if followsFacing then
            table.insert(frame.facingParts, { texture = texture, x = x, y = y, width = width })
        end
        return texture
    end

    -- Stiefel und Beine
    Part(0.35, 0.2, 0.1, 7, 6, 6, 0)
    Part(0.35, 0.2, 0.1, 7, 6, 15, 0)
    Part(0.3, 0.3, 0.45, 5, 4, 7, 6)
    Part(0.3, 0.3, 0.45, 5, 4, 16, 6)
    -- Tunika mit Gürtel
    Part(0.2, 0.55, 0.3, 18, 13, 5, 10)
    Part(0.45, 0.3, 0.15, 18, 2, 5, 13, 1)
    Part(0.95, 0.78, 0.2, 4, 2, 12, 13, 2)
    -- Kopf, Haare, Brille und Nase (die beiden letzten folgen der Blickrichtung)
    Part(1, 0.8, 0.65, 16, 12, 6, 23)
    Part(1, 0.35, 0.7, 18, 4, 5, 34)
    Part(1, 0.35, 0.7, 8, 6, 9, 38)
    Part(1, 0.35, 0.7, 3, 8, 5, 26)
    Part(0.2, 0.15, 0.1, 16, 2, 6, 29, 1)
    Part(0.95, 0.75, 0.2, 5, 5, 11, 27, 2, true)
    Part(0.95, 0.75, 0.2, 5, 5, 17, 27, 2, true)
    Part(1, 0.62, 0.5, 3, 3, 22, 24, 2, true)

    -- Raketenflamme nach einer Sprungfeder
    frame.flame = frame:CreateTexture(nil, "BACKGROUND")
    frame.flame:SetSize(14, 12)
    frame.flame:SetPoint("TOP", frame, "BOTTOM", 0, 2)
    frame.flame:SetColorTexture(1, 0.55, 0.1, 1)
    frame.flame:Hide()

    return frame
end

local function AcquirePlatformView(index)
    local view = platformViews[index]
    if view then
        return view
    end

    view = {}
    view.base = world:CreateTexture(nil, "ARTWORK", nil, 1)
    view.base:SetSize(PLATFORM_WIDTH, PLATFORM_HEIGHT)
    view.shine = world:CreateTexture(nil, "ARTWORK", nil, 2)
    view.shine:SetSize(PLATFORM_WIDTH, 3)
    view.shine:SetPoint("TOPLEFT", view.base, "TOPLEFT", 0, 0)
    view.crack = world:CreateTexture(nil, "ARTWORK", nil, 3)
    view.crack:SetSize(2, PLATFORM_HEIGHT)
    view.crack:SetPoint("TOP", view.base, "TOP", 0, 0)
    view.crack:SetColorTexture(0.2, 0.12, 0.05, 1)
    view.spring = world:CreateTexture(nil, "ARTWORK", nil, 1)
    view.spring:SetColorTexture(0.95, 0.8, 0.2, 1)
    platformViews[index] = view
    return view
end

local function HidePlatformView(view)
    view.base:Hide()
    view.shine:Hide()
    view.crack:Hide()
    view.spring:Hide()
end

local function RenderPlatforms()
    local used = 0
    for _, platform in ipairs(platforms) do
        local screenY = platform.y - cameraY
        local visible = (platform.alive or platform.alpha > 0)
            and screenY > -PLATFORM_HEIGHT - 20 and screenY < FIELD_HEIGHT + 20
        if visible then
            used = used + 1
            local view = AcquirePlatformView(used)
            local color = PLATFORM_COLORS[platform.kind]
            local alpha = platform.alive and 1 or math.max(0, platform.alpha)

            view.base:SetPoint("TOPLEFT", world, "BOTTOMLEFT", platform.x - PLATFORM_WIDTH / 2, screenY)
            view.base:SetColorTexture(color[1], color[2], color[3], alpha)
            view.base:Show()
            view.shine:SetColorTexture(1, 1, 1, 0.3 * alpha)
            view.shine:Show()
            view.crack:SetShown(platform.kind == "breaking")
            view.crack:SetAlpha(alpha)

            if platform.springOffset then
                local springHeight = platform.springUsed and 12 or 7
                view.spring:SetSize(SPRING_WIDTH, springHeight)
                view.spring:SetPoint("BOTTOMLEFT", world, "BOTTOMLEFT",
                    platform.x + platform.springOffset - SPRING_WIDTH / 2, screenY)
                view.spring:SetAlpha(alpha)
                view.spring:Show()
            else
                view.spring:Hide()
            end
        end
    end

    for index = used + 1, #platformViews do
        HidePlatformView(platformViews[index])
    end
end

-- Je höher, desto dunkler wird der Himmel: Wolken verschwinden, Sterne tauchen auf.
local function RenderBackground()
    local difficulty = GetDifficulty(cameraY)
    sky:SetColorTexture(Lerp(0.25, 0.02, difficulty), Lerp(0.45, 0.03, difficulty), Lerp(0.75, 0.1, difficulty), 1)

    local wrapHeight = FIELD_HEIGHT + 60
    for _, cloud in ipairs(clouds) do
        local y = (cloud.y - cameraY * 0.35) % wrapHeight - 30
        cloud.texture:SetPoint("BOTTOMLEFT", field, "BOTTOMLEFT", cloud.x, y)
        cloud.texture:SetAlpha(0.35 * (1 - difficulty))
    end
    for _, star in ipairs(stars) do
        local y = (star.y - cameraY * 0.1) % wrapHeight - 30
        star.texture:SetPoint("BOTTOMLEFT", field, "BOTTOMLEFT", star.x, y)
        star.texture:SetAlpha(math.min(1, difficulty * 1.5) * star.brightness)
    end
end

local function Render()
    RenderBackground()
    RenderPlatforms()

    gnome:SetPoint("BOTTOM", world, "BOTTOMLEFT", player.x, player.y - cameraY)
    gnome.flame:SetShown(boostTimer > 0)
    gnome.flame:SetAlpha(boostTimer / BOOST_FLAME_SECONDS)

    if score ~= shownScore then
        shownScore = score
        heightText:SetText(FormatNumber(score) .. " m")
        recordText:SetText("Rekord: " .. FormatNumber(math.max(GetHighscore(), score)) .. " m")
    end
    hintText:SetShown(state == "running" and score < 15)
end

local function ShowOverlay(title, text, buttonText, onClick)
    overlayTitle:SetText(title)
    overlayText:SetText(text)
    overlayButton:SetText(buttonText)
    overlayButton:SetScript("OnClick", onClick)
    overlay:Show()
end

-- ---------------------------------------------------------------------------
-- Tastatur
-- ---------------------------------------------------------------------------

local function WantsKeyboard()
    return state == "running" or state == "paused"
end

-- Propagation ist im Kampf gesperrt, daher wird die Tastatur nur außerhalb des Kampfes
-- umgeschaltet (Nachholen im OnUpdate).
local function RefreshKeyboard()
    if InCombatLockdown() then
        return
    end
    local wanted = WantsKeyboard()
    if wanted then
        root:SetPropagateKeyboardInput(true)
    end
    root:EnableKeyboard(wanted)
    keyboardEnabled = wanted
end

local function SetPropagation(enabled)
    if keyboardEnabled and not InCombatLockdown() then
        root:SetPropagateKeyboardInput(enabled)
    end
end

local function OnKeyDown(key)
    local action = KEY_ACTIONS[key]
    local handled = false
    if action and not IsControlKeyDown() and not IsAltKeyDown() then
        if state == "running" then
            handled = true
        elseif state == "paused" then
            handled = key == "P"
        end
    end

    SetPropagation(not handled)
    if not handled then
        return
    end

    if action == "pause" then
        if state == "running" then
            GnomeJump.Pause()
        else
            GnomeJump.Resume()
        end
    else
        heldKeys[key] = action
    end
end

local function OnKeyUp(key)
    heldKeys[key] = nil
    SetPropagation(true)
end

-- ---------------------------------------------------------------------------
-- Aufbau
-- ---------------------------------------------------------------------------

local function CreateField()
    local border = CreateFrame("Frame", nil, root, "BackdropTemplate")
    border:SetSize(FIELD_WIDTH + FIELD_BORDER * 2, FIELD_HEIGHT + FIELD_BORDER * 2)
    border:SetPoint("TOP", root, "TOP", 0, -10)
    border:SetBackdrop({ edgeFile = WHITE, edgeSize = FIELD_BORDER })
    border:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)

    field = CreateFrame("Frame", nil, border)
    field:SetSize(FIELD_WIDTH, FIELD_HEIGHT)
    field:SetPoint("CENTER")
    if field.SetClipsChildren then
        field:SetClipsChildren(true)
    end

    sky = field:CreateTexture(nil, "BACKGROUND", nil, 0)
    sky:SetAllPoints()

    -- Hintergrund liegt in einem eigenen Kind-Frame, damit er sauber abgeschnitten wird.
    local backdropLayer = CreateFrame("Frame", nil, field)
    backdropLayer:SetAllPoints()
    for index = 1, STAR_COUNT do
        local texture = backdropLayer:CreateTexture(nil, "BACKGROUND", nil, 1)
        local size = math.random() < 0.2 and 3 or 2
        texture:SetSize(size, size)
        texture:SetColorTexture(1, 1, 0.9, 1)
        stars[index] = {
            texture = texture,
            x = math.random() * (FIELD_WIDTH - 3),
            y = math.random() * (FIELD_HEIGHT + 60),
            brightness = 0.4 + math.random() * 0.6,
        }
    end
    for index = 1, CLOUD_COUNT do
        local texture = backdropLayer:CreateTexture(nil, "BACKGROUND", nil, 2)
        texture:SetSize(50 + math.random(40), 12 + math.random(8))
        texture:SetColorTexture(1, 1, 1, 1)
        clouds[index] = {
            texture = texture,
            x = math.random() * (FIELD_WIDTH - 60),
            y = (index - 1) * (FIELD_HEIGHT + 60) / CLOUD_COUNT,
        }
    end

    world = CreateFrame("Frame", nil, field)
    world:SetAllPoints()
    world:SetFrameLevel(backdropLayer:GetFrameLevel() + 2)

    gnome = CreateGnome(world)
    gnome:SetFrameLevel(world:GetFrameLevel() + 2)

    local hud = CreateFrame("Frame", nil, border)
    hud:SetAllPoints(field)
    hud:SetFrameLevel(world:GetFrameLevel() + 10)

    heightText = CreateText(hud, 18)
    heightText:SetPoint("TOPLEFT", hud, "TOPLEFT", 10, -8)

    recordText = CreateText(hud, 11)
    recordText:SetPoint("TOPRIGHT", hud, "TOPRIGHT", -10, -12)
    recordText:SetTextColor(1, 0.82, 0.2)

    hintText = CreateText(hud, 11)
    hintText:SetPoint("BOTTOM", hud, "BOTTOM", 0, 10)
    hintText:SetText("Pfeile oder A / D: laufen   P: Pause")

    overlay = CreateFrame("Frame", nil, border)
    overlay:SetAllPoints(field)
    overlay:SetFrameLevel(hud:GetFrameLevel() + 10)
    local overlayBackground = overlay:CreateTexture(nil, "BACKGROUND")
    overlayBackground:SetAllPoints()
    overlayBackground:SetColorTexture(0, 0, 0, 0.72)

    overlayTitle = CreateText(overlay, 24)
    overlayTitle:SetPoint("CENTER", overlay, "CENTER", 0, 50)
    overlayTitle:SetTextColor(1, 0.84, 0.0)

    overlayText = CreateText(overlay, 12)
    overlayText:SetPoint("TOP", overlayTitle, "BOTTOM", 0, -12)
    overlayText:SetWidth(FIELD_WIDTH - 40)

    overlayButton = CreateFrame("Button", nil, overlay, "UIPanelButtonTemplate")
    overlayButton:SetSize(120, 24)
    overlayButton:SetPoint("TOP", overlayText, "BOTTOM", 0, -16)
    overlay:Hide()
end

function GnomeJump.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    CreateField()

    root:SetScript("OnKeyDown", function(_, key)
        OnKeyDown(key)
    end)
    root:SetScript("OnKeyUp", function(_, key)
        OnKeyUp(key)
    end)
    root:SetScript("OnHide", ClearHeldKeys)
    root:SetScript("OnUpdate", function(_, elapsed)
        if keyboardEnabled ~= WantsKeyboard() then
            RefreshKeyboard()
        end
        if state == "running" then
            -- Wird z. B. der Chat geöffnet, kommt das Loslassen der Taste nie bei uns an.
            if next(heldKeys) and GetCurrentKeyBoardFocus() then
                ClearHeldKeys()
            end
            -- In kleinen Schritten rechnen, damit Landungen auch bei Rucklern stimmen.
            local remaining = math.min(elapsed, 0.25)
            while remaining > 0 and state == "running" do
                local step = math.min(remaining, MAX_FRAME_SECONDS)
                UpdateGame(step)
                remaining = remaining - step
            end
        end
        Render()
    end)

    return root
end

-- ---------------------------------------------------------------------------
-- Schnittstelle für das Flugspiele-Menü
-- ---------------------------------------------------------------------------

FinishRound = function()
    state = "over"
    ClearHeldKeys()

    local isRecord = SaveResult()
    if isRecord then
        PlaySound(RECORD_SOUND)
    end
    local text = "Höhe: " .. FormatNumber(score) .. " m"
    if isRecord then
        text = text .. "\n\n|cffffd100Neuer Rekord!|r"
    end
    ShowOverlay("ABGESTÜRZT", text, "Nochmal", function()
        GnomeJump.Start()
    end)
    RefreshKeyboard()
end

function GnomeJump.Start()
    platforms = {}
    cameraY = 0
    maxHeight = 0
    score = 0
    shownScore = nil
    boostTimer = 0
    resultSaved = false
    ClearHeldKeys()

    -- Startplattform direkt unter dem Gnom, der sofort losspringt.
    local start = AddPlatform("normal", FIELD_WIDTH / 2, 40)
    nextPlatformY = start.y
    player.x, player.y, player.vx, player.vy = start.x, start.y, 0, JUMP_SPEED
    facing = -1
    SetFacing(1)
    GeneratePlatforms(FIELD_HEIGHT + 200)

    state = "running"
    overlay:Hide()
    RefreshKeyboard()
end

function GnomeJump.Pause()
    if state ~= "running" then
        return
    end
    state = "paused"
    ClearHeldKeys()
    ShowOverlay("PAUSE", "Drücke P oder klicke auf Weiter.", "Weiter", function()
        GnomeJump.Resume()
    end)
end

function GnomeJump.Resume()
    if state ~= "paused" then
        return
    end
    state = "running"
    overlay:Hide()
end

function GnomeJump.IsPaused()
    return state == "paused"
end

function GnomeJump.Stop(reason)
    if state == "running" or state == "paused" then
        local isRecord = SaveResult()
        if reason == "flightEnded" and score > 0 then
            print(PREFIX .. "Gelandet! Gnome-Jump beendet auf " .. FormatNumber(score) .. " m Höhe" ..
                (isRecord and " - neuer Rekord!" or "."))
        end
    end

    state = "idle"
    ClearHeldKeys()
    if overlay then
        overlay:Hide()
    end
    if root then
        RefreshKeyboard()
    end
end

table.insert(addonTable.FlightGames, {
    id = GAME_ID,
    title = "Gnome-Jump",
    description = "Spring als Gnom so hoch du kannst!",
    modes = {
        { id = "normal", title = "Spielen" },
    },
    scoreLabel = "HÖHE (M)",
    module = GnomeJump,
})
