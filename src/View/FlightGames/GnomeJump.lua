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
local PLATFORM_STYLES = {
    normal = { top = { 0.55, 0.9, 0.32 }, body = { 0.58, 0.4, 0.22 }, dark = { 0.36, 0.22, 0.11 } },
    moving = { top = { 0.78, 0.9, 1.0 }, body = { 0.38, 0.6, 0.95 }, dark = { 0.16, 0.28, 0.6 } },
    vanish = { top = { 1, 1, 1 }, body = { 0.9, 0.93, 1.0 }, dark = { 0.62, 0.7, 0.9 } },
    breaking = { top = { 0.82, 0.6, 0.36 }, body = { 0.64, 0.43, 0.22 }, dark = { 0.42, 0.26, 0.12 } },
}

-- Gnom
local GNOME_WIDTH = 28
local GNOME_HEIGHT = 44
local FOOT_HALF_WIDTH = 9
local BOOST_FLAME_SECONDS = 0.6
local JUMP_POSE_SPEED = 250     -- darüber streckt der Gnom die Arme nach oben

-- Darstellung
local CLOUD_COUNT = 6
local STAR_COUNT = 40
local PARTICLE_COUNT = 90
local MILESTONE_METERS = 100
local POPUP_SECONDS = 1.6
local FLASH_SECONDS = 0.7
local WHITE = "Interface\\Buttons\\WHITE8X8"
local CIRCLE_MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local FONT = "Fonts\\FRIZQT__.TTF"
local Sounds = addonTable.FlightSounds
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "
local GOLD = { 1, 0.82, 0.2 }

-- Himmelsfarben nach Schwierigkeit: Tag, Abenddämmerung, Nacht, Weltall
local SKY_STOPS = {
    { at = 0, bottom = { 0.62, 0.84, 1.0 }, top = { 0.24, 0.5, 0.9 } },
    { at = 0.3, bottom = { 0.98, 0.66, 0.46 }, top = { 0.36, 0.3, 0.64 } },
    { at = 0.65, bottom = { 0.2, 0.16, 0.4 }, top = { 0.05, 0.05, 0.17 } },
    { at = 1, bottom = { 0.06, 0.06, 0.16 }, top = { 0.01, 0.01, 0.04 } },
}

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
local fxLayer
local recordLine
local overlay
local overlayPanel
local overlayTitle
local overlayText
local overlayButton
local heightText
local recordText
local hintFrame
local popupText
local flash
local platformViews = {}
local clouds = {}
local stars = {}
local hills = {}
local particles = {}
local nextParticle = 1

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
local trailTimer = 0
local heldKeys = {}
local keyboardEnabled = false
local resultSaved = false
local animTime = 0
local startRecord = 0
local recordCelebrated = false
local lastMilestone = 0
local popupTimer = 0
local flashTimer = 0

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function Lerp(from, to, t)
    return from + (to - from) * t
end

local function Clamp01(value)
    return math.min(1, math.max(0, value))
end

local function LerpColor(from, to, t)
    return { Lerp(from[1], to[1], t), Lerp(from[2], to[2], t), Lerp(from[3], to[3], t) }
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
-- Texturen
-- ---------------------------------------------------------------------------

local function CreateRect(parent, layer, sublevel, red, green, blue, alpha)
    local texture = parent:CreateTexture(nil, layer, nil, sublevel)
    texture:SetTexture(WHITE)
    if red then
        texture:SetVertexColor(red, green, blue, alpha or 1)
    end
    return texture
end

local function CreateCircle(parent, layer, sublevel, size)
    local texture = CreateRect(parent, layer, sublevel)
    texture:SetSize(size, size)
    local mask = parent:CreateMaskTexture()
    mask:SetTexture(CIRCLE_MASK)
    mask:SetAllPoints(texture)
    texture:AddMaskTexture(mask)
    return texture
end

local function SetVerticalGradient(texture, bottom, top, bottomAlpha, topAlpha)
    texture:SetGradient("VERTICAL",
        CreateColor(bottom[1], bottom[2], bottom[3], bottomAlpha or 1),
        CreateColor(top[1], top[2], top[3], topAlpha or bottomAlpha or 1))
end

local function SetShownAll(textures, shown)
    for _, texture in ipairs(textures) do
        texture:SetShown(shown)
    end
end

local function CreateText(parent, size)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, "OUTLINE")
    text:SetTextColor(1, 1, 1)
    return text
end

-- ---------------------------------------------------------------------------
-- Partikel und Einblendungen
-- ---------------------------------------------------------------------------

local function EmitParticle(x, y, vx, vy, life, size, color, gravity, additive)
    local particle = particles[nextParticle]
    if not particle then
        particle = { texture = CreateRect(fxLayer, "ARTWORK", 0) }
        particles[nextParticle] = particle
    end
    nextParticle = nextParticle % PARTICLE_COUNT + 1

    particle.x, particle.y, particle.vx, particle.vy = x, y, vx, vy
    particle.life, particle.maxLife = life, life
    particle.size = size
    particle.gravity = gravity or 0
    particle.texture:SetVertexColor(color[1], color[2], color[3], 1)
    particle.texture:SetBlendMode(additive and "ADD" or "BLEND")
    particle.texture:Show()
end

-- Streut count Partikel in einem Winkelbereich (Bogenmaß, 0 = rechts, pi/2 = oben).
local function Burst(x, y, count, colors, angleFrom, angleTo, speedMin, speedMax, life, size, gravity, additive)
    for _ = 1, count do
        local angle = Lerp(angleFrom, angleTo, math.random())
        local speed = Lerp(speedMin, speedMax, math.random())
        local color = colors[math.random(#colors)]
        EmitParticle(x, y, math.cos(angle) * speed, math.sin(angle) * speed,
            life * (0.7 + math.random() * 0.3), size * (0.7 + math.random() * 0.6), color, gravity, additive)
    end
end

local DUST_COLORS = { { 1, 1, 1 }, { 0.92, 0.95, 0.9 } }
local SPARK_COLORS = { { 1, 0.9, 0.3 }, { 1, 0.6, 0.15 }, { 1, 1, 0.7 } }
local WOOD_COLORS = { { 0.64, 0.43, 0.22 }, { 0.42, 0.26, 0.12 }, { 0.82, 0.6, 0.36 } }
local PUFF_COLORS = { { 1, 1, 1 }, { 0.85, 0.9, 1 } }
local CONFETTI_COLORS = { { 1, 0.82, 0.2 }, { 1, 0.35, 0.7 }, { 0.3, 0.8, 1 }, { 0.45, 0.95, 0.4 } }

local function ShowPopup(text, color)
    popupText:SetText(text)
    popupText:SetTextColor(color[1], color[2], color[3])
    popupTimer = POPUP_SECONDS
end

local function UpdateParticles(elapsed)
    for _, particle in ipairs(particles) do
        if particle.life > 0 then
            particle.life = particle.life - elapsed
            if particle.life <= 0 then
                particle.texture:Hide()
            else
                particle.vy = particle.vy - particle.gravity * elapsed
                particle.x = particle.x + particle.vx * elapsed
                particle.y = particle.y + particle.vy * elapsed
            end
        end
    end
end

local function ClearParticles()
    for _, particle in ipairs(particles) do
        particle.life = 0
        particle.texture:Hide()
    end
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
    local platform = { kind = kind, x = x, y = y, alive = true, alpha = 1, phase = math.random() * 6.28 }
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
    for _, part in ipairs(gnome.parts) do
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
        Sounds.Play("spring")
        Burst(platform.x + platform.springOffset, platform.y + 14, 16, SPARK_COLORS,
            math.pi * 0.2, math.pi * 0.8, 120, 260, 0.6, 3, 500, true)
    else
        player.vy = JUMP_SPEED
        Burst(player.x - 6, platform.y + 2, 3, DUST_COLORS, math.pi * 0.85, math.pi, 40, 90, 0.35, 3, 60)
        Burst(player.x + 6, platform.y + 2, 3, DUST_COLORS, 0, math.pi * 0.15, 40, 90, 0.35, 3, 60)
    end

    if platform.kind == "vanish" then
        platform.alive = false
        platform.fading = true
        Sounds.Play("platformVanish")
        Burst(platform.x, platform.y - PLATFORM_HEIGHT / 2, 12, PUFF_COLORS,
            0, math.pi * 2, 30, 110, 0.5, 5, 0)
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
            platform.alpha = platform.alpha - elapsed * (platform.broken and 1.6 or 3)
            if platform.broken then
                platform.breakAge = platform.breakAge + elapsed
                platform.fallSpeed = platform.fallSpeed + GRAVITY * elapsed
                platform.y = platform.y - platform.fallSpeed * elapsed
            end
        end
    end
end

local function UpdateProgressEffects()
    if not recordCelebrated and startRecord > 0 and score > startRecord then
        recordCelebrated = true
        lastMilestone = math.floor(score / MILESTONE_METERS)
        ShowPopup("NEUER REKORD!", GOLD)
        Sounds.Play("record")
        Burst(player.x, player.y + GNOME_HEIGHT, 36, CONFETTI_COLORS, 0, math.pi * 2, 80, 240, 1.3, 4, 250)
        return
    end

    local milestone = math.floor(score / MILESTONE_METERS)
    if milestone > lastMilestone then
        lastMilestone = milestone
        ShowPopup(FormatNumber(milestone * MILESTONE_METERS) .. " m", { 1, 1, 1 })
        Sounds.Play("chime")
    end
end

local function UpdateGame(elapsed)
    animTime = animTime + elapsed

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
                    platform.breakAge = 0
                    Sounds.Play("platformBreak")
                    Burst(platform.x, platform.y - PLATFORM_HEIGHT / 2, 10, WOOD_COLORS,
                        math.pi * 0.1, math.pi * 0.9, 60, 160, 0.7, 3, 700)
                else
                    LandOn(platform)
                    break
                end
            end
        end
    end

    boostTimer = math.max(0, boostTimer - elapsed)
    if boostTimer > 0 then
        trailTimer = trailTimer - elapsed
        if trailTimer <= 0 then
            trailTimer = 0.012
            EmitParticle(player.x + (math.random() - 0.5) * 8, player.y - 4,
                (math.random() - 0.5) * 40, -80 - math.random() * 80,
                0.35, 3 + math.random() * 3, SPARK_COLORS[math.random(#SPARK_COLORS)], 0, true)
        end
    end

    if player.y > maxHeight then
        maxHeight = player.y
        score = math.floor(maxHeight / PIXELS_PER_METER)
        UpdateProgressEffects()
    end
    cameraY = math.max(cameraY, player.y - FIELD_HEIGHT * CAMERA_FOLLOW)

    GeneratePlatforms(cameraY + FIELD_HEIGHT + 200)
    RemovePassedPlatforms()
    UpdateParticles(elapsed)
    popupTimer = math.max(0, popupTimer - elapsed)

    if player.y + GNOME_HEIGHT < cameraY then
        FinishRound()
    end
end

-- ---------------------------------------------------------------------------
-- Gnom
-- ---------------------------------------------------------------------------

local function CreateGnome(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(GNOME_WIDTH, GNOME_HEIGHT)
    frame.parts = {}
    frame.jumpPose = {}
    frame.fallPose = {}

    -- Koordinaten gelten für Blickrichtung rechts und werden für links gespiegelt.
    local function Part(color, width, height, x, y, sublevel, pose)
        local texture = CreateRect(frame, "ARTWORK", sublevel or 0, color[1], color[2], color[3], color[4])
        texture:SetSize(width, height)
        texture:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, y)
        table.insert(frame.parts, { texture = texture, x = x, y = y, width = width })
        if pose then
            table.insert(pose, texture)
        end
        return texture
    end

    local boot = { 0.32, 0.19, 0.1 }
    local bootLight = { 0.5, 0.32, 0.18 }
    local pants = { 0.26, 0.3, 0.52 }
    local tunic = { 0.22, 0.6, 0.32 }
    local tunicShade = { 0.14, 0.43, 0.23 }
    local skin = { 1, 0.8, 0.66 }
    local hair = { 1, 0.38, 0.72 }
    local hairShade = { 0.82, 0.24, 0.56 }
    local gold = { 0.95, 0.75, 0.2 }
    local dark = { 0.16, 0.12, 0.1 }

    -- Beine: gestreckt beim Fallen, angezogen beim Springen
    Part(boot, 8, 5, 5, 0, 0, frame.fallPose)
    Part(boot, 8, 5, 15, 0, 0, frame.fallPose)
    Part(bootLight, 6, 1, 7, 4, 1, frame.fallPose)
    Part(bootLight, 6, 1, 17, 4, 1, frame.fallPose)
    Part(pants, 5, 5, 7, 5, 0, frame.fallPose)
    Part(pants, 5, 5, 16, 5, 0, frame.fallPose)

    Part(boot, 8, 5, 4, 4, 0, frame.jumpPose)
    Part(boot, 8, 5, 16, 3, 0, frame.jumpPose)
    Part(bootLight, 6, 1, 6, 8, 1, frame.jumpPose)
    Part(bootLight, 6, 1, 18, 7, 1, frame.jumpPose)
    Part(pants, 5, 2, 7, 8, 0, frame.jumpPose)
    Part(pants, 5, 2, 16, 8, 0, frame.jumpPose)

    -- Tunika mit Gürtel
    Part(tunic, 18, 13, 5, 10, 1)
    Part(tunicShade, 3, 13, 5, 10, 2)
    Part(tunicShade, 18, 2, 5, 10, 2)
    Part({ 0.45, 0.28, 0.13 }, 18, 2, 5, 14, 3)
    Part(gold, 4, 2, 14, 14, 4)

    -- Arme: hängend beim Fallen, nach oben gestreckt beim Springen
    Part(tunicShade, 3, 7, 2, 14, 3, frame.fallPose)
    Part(tunic, 3, 7, 23, 14, 3, frame.fallPose)
    Part(skin, 3, 3, 2, 11, 3, frame.fallPose)
    Part(skin, 3, 3, 23, 11, 3, frame.fallPose)

    Part(tunicShade, 3, 7, 2, 19, 3, frame.jumpPose)
    Part(tunic, 3, 7, 23, 19, 3, frame.jumpPose)
    Part(skin, 3, 3, 2, 26, 3, frame.jumpPose)
    Part(skin, 3, 3, 23, 26, 3, frame.jumpPose)

    -- Kopf
    Part(skin, 16, 12, 6, 23, 1)
    Part({ 1, 0.6, 0.6, 0.8 }, 3, 2, 18, 25, 2)
    Part({ 0.55, 0.2, 0.2 }, 4, 1, 15, 24, 2)
    Part({ 1, 0.66, 0.52 }, 4, 3, 21, 25, 3)

    -- Haare mit Dutt
    Part(hair, 18, 4, 5, 34, 2)
    Part(hairShade, 18, 1, 5, 34, 3)
    Part(hair, 8, 5, 9, 38, 2)
    Part(hairShade, 2, 5, 9, 38, 3)
    Part(hair, 4, 10, 4, 25, 2)
    Part(hairShade, 4, 2, 4, 25, 3)

    -- Schutzbrille
    Part(dark, 16, 2, 6, 29, 3)
    Part(gold, 5, 5, 11, 27, 4)
    Part(gold, 5, 5, 17, 27, 4)
    Part({ 0.45, 0.85, 1 }, 3, 3, 12, 28, 5)
    Part({ 0.45, 0.85, 1 }, 3, 3, 18, 28, 5)
    Part({ 1, 1, 1 }, 1, 1, 12, 30, 6)
    Part({ 1, 1, 1 }, 1, 1, 18, 30, 6)

    -- Raketenflamme nach einer Sprungfeder
    frame.flame = {}
    local flameColors = { { 1, 0.3, 0.05, 0.9 }, { 1, 0.6, 0.1, 1 }, { 1, 0.95, 0.6, 1 } }
    local flameSizes = { { 16, 16 }, { 11, 12 }, { 6, 8 } }
    for index, color in ipairs(flameColors) do
        local texture = CreateRect(frame, "BACKGROUND", index, color[1], color[2], color[3], color[4])
        texture:SetBlendMode("ADD")
        texture:SetPoint("TOP", frame, "BOTTOM", 0, 3)
        texture:Hide()
        frame.flame[index] = { texture = texture, width = flameSizes[index][1], height = flameSizes[index][2] }
    end

    SetShownAll(frame.jumpPose, false)
    return frame
end

local function RenderGnome()
    gnome:SetPoint("BOTTOM", world, "BOTTOMLEFT", player.x, player.y - cameraY)

    local jumping = player.vy > JUMP_POSE_SPEED
    if gnome.jumping ~= jumping then
        gnome.jumping = jumping
        SetShownAll(gnome.jumpPose, jumping)
        SetShownAll(gnome.fallPose, not jumping)
    end

    local boost = boostTimer / BOOST_FLAME_SECONDS
    for _, flame in ipairs(gnome.flame) do
        if boost > 0 then
            local flicker = 0.75 + math.random() * 0.5
            flame.texture:SetSize(flame.width * (0.6 + 0.4 * boost), flame.height * flicker * (0.5 + 0.5 * boost))
            flame.texture:SetAlpha(math.min(1, boost * 2))
            flame.texture:Show()
        else
            flame.texture:Hide()
        end
    end
end

-- ---------------------------------------------------------------------------
-- Plattform-Darstellung
-- ---------------------------------------------------------------------------

local function AcquirePlatformView(index)
    local view = platformViews[index]
    if view then
        return view
    end

    local width, height = PLATFORM_WIDTH, PLATFORM_HEIGHT
    local frame = CreateFrame("Frame", nil, world)
    frame:SetSize(width, height)
    frame:SetFrameLevel(world:GetFrameLevel() + 1)
    view = { frame = frame }

    view.shadow = CreateRect(frame, "BACKGROUND", 0, 0, 0, 0.08, 0.22)
    view.shadow:SetSize(width - 10, 4)
    view.shadow:SetPoint("TOP", frame, "BOTTOM", 0, 1)

    -- Abgerundeter Körper: Mittelteil plus zwei Halbkreise an den Enden
    view.body = CreateRect(frame, "ARTWORK", 0)
    view.body:SetPoint("TOPLEFT", frame, "TOPLEFT", height / 2, 0)
    view.body:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -height / 2, 0)
    view.capLeft = CreateCircle(frame, "ARTWORK", 0, height)
    view.capLeft:SetPoint("LEFT")
    view.capRight = CreateCircle(frame, "ARTWORK", 0, height)
    view.capRight:SetPoint("RIGHT")

    view.top = CreateRect(frame, "ARTWORK", 2)
    view.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 3, 0)
    view.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, 0)
    view.top:SetHeight(4)

    -- Gras: herabhängende Spitzen und kleine Halme
    local green = PLATFORM_STYLES.normal.top
    view.grass = {}
    for _, spec in ipairs({ { 9, -4, 4, 3 }, { 24, -4, 5, 2 }, { 41, -4, 4, 3 }, { 8, 2, 2, 2 }, { 46, 2, 2, 3 } }) do
        local blade = CreateRect(frame, "ARTWORK", 2, green[1], green[2], green[3])
        blade:SetSize(spec[3], spec[4])
        if spec[2] < 0 then
            blade:SetPoint("TOPLEFT", frame, "TOPLEFT", spec[1], spec[2])
        else
            blade:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", spec[1], 0)
        end
        table.insert(view.grass, blade)
    end

    -- Bewegliche Plattform: Nieten und pulsierendes Licht
    view.rivets = {}
    for _, side in ipairs({ { "LEFT", 5 }, { "RIGHT", -5 } }) do
        local rivet = CreateCircle(frame, "ARTWORK", 3, 4)
        rivet:SetVertexColor(0.1, 0.18, 0.4, 1)
        rivet:SetPoint(side[1], frame, side[1], side[2], -1)
        table.insert(view.rivets, rivet)
    end
    view.light = CreateCircle(frame, "ARTWORK", 4, 7)
    view.light:SetVertexColor(0.5, 1, 1, 1)
    view.light:SetBlendMode("ADD")
    view.light:SetPoint("CENTER", frame, "CENTER", 0, -1)

    -- Zerbrechliche Plattform: Bretterfugen und Risse
    view.planks = {}
    for _, x in ipairs({ math.floor(width / 3), math.floor(width * 2 / 3) }) do
        local plank = CreateRect(frame, "ARTWORK", 3, 0.3, 0.17, 0.07, 1)
        plank:SetSize(1, height - 3)
        plank:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, 0)
        table.insert(view.planks, plank)
    end
    for _, spec in ipairs({ { -3, 0.5 }, { 2, -0.6 } }) do
        local crack = CreateRect(frame, "ARTWORK", 4, 0.22, 0.12, 0.05, 1)
        crack:SetSize(1, 7)
        crack:SetPoint("CENTER", frame, "CENTER", spec[1], -1)
        crack:SetRotation(spec[2])
        table.insert(view.planks, crack)
    end

    -- Hälften einer zerbrochenen Plattform
    local wood = PLATFORM_STYLES.breaking
    view.halves = {}
    for halfIndex = 1, 2 do
        local half = CreateRect(frame, "ARTWORK", 0)
        half:SetSize(width / 2 - 1, height)
        SetVerticalGradient(half, wood.dark, wood.body)
        view.halves[halfIndex] = half
    end

    -- Sprungfeder: Sockel, Spiralwindungen, Kappe
    view.spring = {}
    view.springBase = CreateRect(frame, "ARTWORK", 5, 0.25, 0.25, 0.3, 1)
    view.springBase:SetSize(SPRING_WIDTH, 2)
    view.springCoils = {}
    for coilIndex = 1, 3 do
        local coil = CreateRect(frame, "ARTWORK", 5, 0.82, 0.84, 0.9, 1)
        coil:SetSize(SPRING_WIDTH - 3, 2)
        view.springCoils[coilIndex] = coil
        table.insert(view.spring, coil)
    end
    view.springCap = CreateRect(frame, "ARTWORK", 6, 0.92, 0.22, 0.2, 1)
    view.springCap:SetSize(SPRING_WIDTH + 4, 3)
    view.springShine = CreateRect(frame, "ARTWORK", 7, 1, 0.6, 0.55, 1)
    view.springShine:SetSize(SPRING_WIDTH, 1)
    view.springShine:SetPoint("TOP", view.springCap, "TOP", 0, 0)
    table.insert(view.spring, view.springBase)
    table.insert(view.spring, view.springCap)
    table.insert(view.spring, view.springShine)

    platformViews[index] = view
    return view
end

local function ApplyPlatformStyle(view, kind, broken)
    local key = broken and "broken" or kind
    if view.style == key then
        return
    end
    view.style = key

    local style = PLATFORM_STYLES[kind]
    local whole = not broken
    for _, texture in ipairs({ view.body, view.capLeft, view.capRight }) do
        SetVerticalGradient(texture, style.dark, style.body)
        texture:SetShown(whole)
    end
    view.top:SetVertexColor(style.top[1], style.top[2], style.top[3], kind == "normal" and 1 or 0.55)
    view.top:SetShown(whole)
    view.shadow:SetShown(whole)
    SetShownAll(view.grass, whole and kind == "normal")
    SetShownAll(view.rivets, whole and kind == "moving")
    view.light:SetShown(whole and kind == "moving")
    SetShownAll(view.planks, whole and kind == "breaking")
    SetShownAll(view.halves, broken)
end

local function RenderSpring(view, platform)
    if not platform.springOffset then
        SetShownAll(view.spring, false)
        return
    end

    local centerX = PLATFORM_WIDTH / 2 + platform.springOffset
    local springHeight = platform.springUsed and 16 or 9
    view.springBase:SetPoint("BOTTOM", view.frame, "TOPLEFT", centerX, 0)
    for index, coil in ipairs(view.springCoils) do
        local shift = (index % 2 == 0) and 1 or -1
        coil:SetPoint("BOTTOM", view.frame, "TOPLEFT", centerX + shift, index * (springHeight - 3) / 4)
    end
    view.springCap:SetPoint("BOTTOM", view.frame, "TOPLEFT", centerX, springHeight - 3)
    SetShownAll(view.spring, true)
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
            local frame = view.frame
            ApplyPlatformStyle(view, platform.kind, platform.broken)

            local alpha = platform.alive and 1 or math.max(0, platform.alpha)
            if platform.kind == "vanish" and platform.alive then
                alpha = 0.72 + 0.22 * math.sin(animTime * 5 + platform.phase)
            end
            frame:SetAlpha(alpha)
            frame:SetPoint("TOPLEFT", world, "BOTTOMLEFT", platform.x - PLATFORM_WIDTH / 2, screenY)
            frame:Show()

            if platform.kind == "moving" then
                view.light:SetAlpha(0.45 + 0.45 * math.sin(animTime * 6 + platform.phase))
            end

            if platform.broken then
                local age = platform.breakAge
                local spread = age * 50
                view.halves[1]:SetPoint("CENTER", frame, "CENTER", -PLATFORM_WIDTH / 4 - spread, 0)
                view.halves[1]:SetRotation(age * 4)
                view.halves[2]:SetPoint("CENTER", frame, "CENTER", PLATFORM_WIDTH / 4 + spread, 0)
                view.halves[2]:SetRotation(-age * 4)
            end

            RenderSpring(view, platform)
        end
    end

    for index = used + 1, #platformViews do
        platformViews[index].frame:Hide()
    end
end

-- ---------------------------------------------------------------------------
-- Hintergrund und HUD
-- ---------------------------------------------------------------------------

local function GetSkyColors(difficulty)
    for index = 2, #SKY_STOPS do
        local from, to = SKY_STOPS[index - 1], SKY_STOPS[index]
        if difficulty <= to.at then
            local t = (difficulty - from.at) / (to.at - from.at)
            return LerpColor(from.bottom, to.bottom, t), LerpColor(from.top, to.top, t)
        end
    end
    local last = SKY_STOPS[#SKY_STOPS]
    return last.bottom, last.top
end

-- Je höher, desto dunkler wird der Himmel: Wolken verschwinden, Sterne tauchen auf.
local function RenderBackground()
    local difficulty = GetDifficulty(cameraY)
    local bottom, top = GetSkyColors(difficulty)
    SetVerticalGradient(sky, bottom, top)

    for _, hill in ipairs(hills) do
        local y = hill.y - cameraY * hill.parallax
        hill.texture:SetPoint("CENTER", field, "BOTTOMLEFT", hill.x, y)
        hill.texture:SetShown(y > -hill.size)
    end

    local wrapHeight = FIELD_HEIGHT + 100
    local cloudAlpha = 0.85 * (1 - Clamp01(difficulty * 1.8))
    for _, cloud in ipairs(clouds) do
        local y = (cloud.y - cameraY * cloud.parallax) % wrapHeight - 50
        local x = (cloud.x + animTime * cloud.drift) % (FIELD_WIDTH + 100) - 80
        cloud.frame:SetPoint("BOTTOMLEFT", field, "BOTTOMLEFT", x, y)
        cloud.frame:SetAlpha(cloudAlpha * cloud.brightness)
        cloud.frame:SetShown(cloudAlpha > 0.01)
    end

    local starAlpha = Clamp01((difficulty - 0.25) * 2.5)
    for _, star in ipairs(stars) do
        local y = (star.y - cameraY * 0.08) % wrapHeight - 50
        star.texture:SetPoint("CENTER", field, "BOTTOMLEFT", star.x, y)
        local twinkle = 0.65 + 0.35 * math.sin(animTime * star.speed + star.phase)
        star.texture:SetAlpha(starAlpha * star.brightness * twinkle)
    end
end

local function RenderParticles()
    for _, particle in ipairs(particles) do
        if particle.life > 0 then
            local remaining = particle.life / particle.maxLife
            local size = math.max(1, particle.size * (0.4 + 0.6 * remaining))
            particle.texture:SetSize(size, size)
            particle.texture:SetPoint("CENTER", world, "BOTTOMLEFT", particle.x, particle.y - cameraY)
            particle.texture:SetAlpha(math.min(1, remaining * 1.5))
        end
    end
end

local function RenderRecordLine()
    local y = startRecord * PIXELS_PER_METER - cameraY
    local visible = startRecord > 0 and y > -10 and y < FIELD_HEIGHT + 10
    recordLine:SetShown(visible)
    if visible then
        recordLine:SetPoint("BOTTOMLEFT", world, "BOTTOMLEFT", 0, y - 1)
        recordLine:SetAlpha(recordCelebrated and 0.35 or 0.55 + 0.25 * math.sin(animTime * 4))
    end
end

local function RenderEffects()
    if popupTimer > 0 then
        local age = POPUP_SECONDS - popupTimer
        popupText:SetPoint("CENTER", field, "TOP", 0, -95 + age * 18)
        popupText:SetAlpha(math.min(1, popupTimer / 0.5, age / 0.12))
        popupText:Show()
    else
        popupText:Hide()
    end

    flash:SetShown(flashTimer > 0)
    flash:SetAlpha(flashTimer / FLASH_SECONDS)
end

local function Render()
    RenderBackground()
    RenderRecordLine()
    RenderPlatforms()
    RenderGnome()
    RenderParticles()
    RenderEffects()

    if score ~= shownScore then
        shownScore = score
        heightText:SetText(FormatNumber(score) .. " m")
        recordText:SetText(FormatNumber(math.max(GetHighscore(), score)) .. " m")
    end
    hintFrame:SetShown(state == "running" and score < 15)
end

local function ShowOverlay(title, text, buttonText, onClick)
    overlayTitle:SetText(title)
    overlayText:SetText(text)
    overlayButton:SetText(buttonText)
    overlayButton:SetScript("OnClick", onClick)
    overlayPanel:SetHeight(math.floor(overlayText:GetStringHeight() + 112))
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

local function CreateCloud(parent, scale)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(64 * scale, 30 * scale)

    local function Puff(size, x)
        local puff = CreateCircle(frame, "BACKGROUND", 3, size * scale)
        puff:SetVertexColor(1, 1, 1, 1)
        puff:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x * scale, 0)
    end
    Puff(22, 0)
    Puff(32, 13)
    Puff(24, 36)
    local base = CreateRect(frame, "BACKGROUND", 3, 1, 1, 1, 1)
    base:SetSize(44 * scale, 9 * scale)
    base:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10 * scale, 0)
    local shade = CreateRect(frame, "BACKGROUND", 4, 0.78, 0.84, 0.95, 1)
    shade:SetSize(44 * scale, 2 * scale)
    shade:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10 * scale, 0)
    return frame
end

local function CreateBackground(layer)
    sky = field:CreateTexture(nil, "BACKGROUND", nil, 0)
    sky:SetTexture(WHITE)
    sky:SetAllPoints()

    for index = 1, STAR_COUNT do
        local size = math.random() < 0.2 and 3 or 2
        local texture = CreateRect(layer, "BACKGROUND", 1, 1, 1, 0.9, 1)
        texture:SetSize(size, size)
        if size == 3 then
            texture:SetRotation(math.pi / 4)
        end
        stars[index] = {
            texture = texture,
            x = math.random() * FIELD_WIDTH,
            y = math.random() * (FIELD_HEIGHT + 100),
            brightness = 0.4 + math.random() * 0.6,
            speed = 1.5 + math.random() * 3,
            phase = math.random() * 6.28,
        }
    end

    -- Ferne Berge (gedrehte Quadrate) und nahe Hügel (Kreise) am Startpunkt
    local mountains = { { 40, 150 }, { 150, 190 }, { 270, 160 }, { 350, 130 } }
    for _, spec in ipairs(mountains) do
        local texture = CreateRect(layer, "BACKGROUND", 2, 0.5, 0.64, 0.86, 1)
        texture:SetSize(spec[2], spec[2])
        texture:SetRotation(math.pi / 4)
        table.insert(hills, { texture = texture, x = spec[1], y = 0, size = spec[2], parallax = 0.15 })
    end
    local hillSpecs = { { 20, 160 }, { 175, 200 }, { 330, 170 } }
    for index, spec in ipairs(hillSpecs) do
        local texture = CreateCircle(layer, "BACKGROUND", 4, spec[2])
        local tint = index % 2 == 0 and 0.06 or 0
        texture:SetVertexColor(0.36 + tint, 0.66 + tint, 0.42, 1)
        table.insert(hills, { texture = texture, x = spec[1], y = -spec[2] * 0.3, size = spec[2], parallax = 0.35 })
    end

    for index = 1, CLOUD_COUNT do
        local scale = 0.7 + math.random() * 0.6
        clouds[index] = {
            frame = CreateCloud(layer, scale),
            x = math.random() * FIELD_WIDTH,
            y = 60 + (index - 1) * (FIELD_HEIGHT + 100) / CLOUD_COUNT,
            parallax = 0.25 + scale * 0.15,
            drift = 4 + math.random() * 8,
            brightness = 0.7 + math.random() * 0.3,
        }
    end
end

local function CreateRecordLine()
    recordLine = CreateFrame("Frame", nil, world)
    recordLine:SetSize(FIELD_WIDTH, 14)
    recordLine:SetFrameLevel(world:GetFrameLevel() + 1)
    for x = 0, FIELD_WIDTH, 16 do
        local dash = CreateRect(recordLine, "ARTWORK", 0, GOLD[1], GOLD[2], GOLD[3], 1)
        dash:SetSize(9, 2)
        dash:SetPoint("BOTTOMLEFT", recordLine, "BOTTOMLEFT", x, 0)
    end
    local label = CreateText(recordLine, 9)
    label:SetPoint("BOTTOMRIGHT", recordLine, "BOTTOMRIGHT", -6, 4)
    label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    label:SetText("REKORD")
    recordLine:Hide()
end

local function CreateHud(parent)
    local hud = CreateFrame("Frame", nil, parent)
    hud:SetAllPoints(field)
    hud:SetFrameLevel(world:GetFrameLevel() + 10)

    -- Abdunklung oben, damit die Anzeige auf jedem Himmel lesbar bleibt
    local topShade = CreateRect(hud, "BACKGROUND", 0)
    topShade:SetPoint("TOPLEFT")
    topShade:SetPoint("TOPRIGHT")
    topShade:SetHeight(48)
    SetVerticalGradient(topShade, { 0, 0, 0 }, { 0, 0, 0 }, 0, 0.45)

    flash = CreateRect(hud, "BACKGROUND", 1)
    flash:SetAllPoints()
    SetVerticalGradient(flash, { 1, 0.1, 0.1 }, { 1, 0.1, 0.1 }, 0.55, 0)
    flash:Hide()

    local heightLabel = CreateText(hud, 9)
    heightLabel:SetPoint("TOPLEFT", hud, "TOPLEFT", 10, -7)
    heightLabel:SetTextColor(0.8, 0.85, 0.95)
    heightLabel:SetText("HÖHE")

    heightText = CreateText(hud, 20)
    heightText:SetPoint("TOPLEFT", heightLabel, "BOTTOMLEFT", 0, -2)

    local recordLabel = CreateText(hud, 9)
    recordLabel:SetPoint("TOPRIGHT", hud, "TOPRIGHT", -10, -7)
    recordLabel:SetTextColor(0.8, 0.85, 0.95)
    recordLabel:SetText("REKORD")

    recordText = CreateText(hud, 14)
    recordText:SetPoint("TOPRIGHT", recordLabel, "BOTTOMRIGHT", 0, -3)
    recordText:SetTextColor(GOLD[1], GOLD[2], GOLD[3])

    popupText = CreateText(hud, 20)
    popupText:Hide()

    hintFrame = CreateFrame("Frame", nil, hud)
    hintFrame:SetPoint("BOTTOM", hud, "BOTTOM", 0, 12)
    local hintText = CreateText(hintFrame, 11)
    hintText:SetPoint("CENTER")
    hintText:SetText("Pfeile oder A / D: laufen    P: Pause")
    hintFrame:SetSize(hintText:GetStringWidth() + 24, 22)
    local hintBackground = CreateRect(hintFrame, "BACKGROUND", 0, 0, 0, 0, 0.45)
    hintBackground:SetAllPoints()

    return hud
end

local function CreateOverlay(parent, hud)
    overlay = CreateFrame("Frame", nil, parent)
    overlay:SetAllPoints(field)
    overlay:SetFrameLevel(hud:GetFrameLevel() + 10)
    overlay:EnableMouse(true)
    local dim = CreateRect(overlay, "BACKGROUND", 0, 0, 0, 0.05, 0.55)
    dim:SetAllPoints()

    overlayPanel = CreateFrame("Frame", nil, overlay, "BackdropTemplate")
    overlayPanel:SetSize(250, 150)
    overlayPanel:SetPoint("CENTER", overlay, "CENTER", 0, 10)
    overlayPanel:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    overlayPanel:SetBackdropColor(0.05, 0.06, 0.1, 0.94)
    overlayPanel:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)

    local accent = CreateRect(overlayPanel, "ARTWORK", 0)
    accent:SetPoint("TOPLEFT", overlayPanel, "TOPLEFT", 1, -1)
    accent:SetPoint("TOPRIGHT", overlayPanel, "TOPRIGHT", -1, -1)
    accent:SetHeight(3)
    accent:SetGradient("HORIZONTAL", CreateColor(0.15, 0.45, 0.8, 1), CreateColor(GOLD[1], GOLD[2], GOLD[3], 1))

    overlayTitle = CreateText(overlayPanel, 22)
    overlayTitle:SetPoint("TOP", overlayPanel, "TOP", 0, -20)
    overlayTitle:SetTextColor(1, 0.84, 0.0)

    overlayText = CreateText(overlayPanel, 12)
    overlayText:SetPoint("TOP", overlayTitle, "BOTTOM", 0, -12)
    overlayText:SetWidth(220)
    overlayText:SetSpacing(3)

    overlayButton = CreateFrame("Button", nil, overlayPanel, "UIPanelButtonTemplate")
    overlayButton:SetSize(120, 24)
    overlayButton:SetPoint("BOTTOM", overlayPanel, "BOTTOM", 0, 16)
    overlay:Hide()
end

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

    -- Hintergrund liegt in einem eigenen Kind-Frame, damit er sauber abgeschnitten wird.
    local backdropLayer = CreateFrame("Frame", nil, field)
    backdropLayer:SetAllPoints()
    CreateBackground(backdropLayer)

    world = CreateFrame("Frame", nil, field)
    world:SetAllPoints()
    world:SetFrameLevel(backdropLayer:GetFrameLevel() + 2)

    CreateRecordLine()

    gnome = CreateGnome(world)
    gnome:SetFrameLevel(world:GetFrameLevel() + 2)

    fxLayer = CreateFrame("Frame", nil, world)
    fxLayer:SetAllPoints()
    fxLayer:SetFrameLevel(world:GetFrameLevel() + 3)

    local hud = CreateHud(border)
    CreateOverlay(border, hud)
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
        flashTimer = math.max(0, flashTimer - elapsed)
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
    flashTimer = FLASH_SECONDS

    local isRecord = SaveResult()
    if isRecord and not recordCelebrated then
        Sounds.Play("record")
    else
        Sounds.Play("gameOver")
    end
    local text = "Höhe: |cffffffff" .. FormatNumber(score) .. " m|r\n" ..
        "|cffaab4c8Rekord: " .. FormatNumber(math.max(GetHighscore(), score)) .. " m|r"
    if isRecord then
        text = text .. "\n|cffffd100Neuer Rekord!|r"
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
    trailTimer = 0
    resultSaved = false
    startRecord = GetHighscore()
    recordCelebrated = false
    lastMilestone = 0
    popupTimer = 0
    flashTimer = 0
    ClearParticles()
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
    Sounds.Play("start")
    RefreshKeyboard()
end

function GnomeJump.Pause()
    if state ~= "running" then
        return
    end
    state = "paused"
    ClearHeldKeys()
    Sounds.Play("pause")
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
    Sounds.Play("resume")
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
    description = "Von Plattform zu Plattform nach oben.",
    accent = { 0.42, 0.75, 0.4 },
    modes = {
        { id = "normal", title = "Spielen" },
    },
    scoreLabel = "HÖHE (M)",
    module = GnomeJump,
})
