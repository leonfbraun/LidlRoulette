local addonName, addonTable = ...

-- Edelstein-Rausch: Match-3. Zwei benachbarte Steine tauschen, drei oder mehr gleiche in einer
-- Reihe verschwinden. Vierer, Fünfer und L-/T-Formen erzeugen Spezialsteine:
--   4 in einer Reihe  -> Blitzstein (räumt die ganze Zeile bzw. Spalte ab)
--   L- oder T-Form    -> Bombe (räumt 3x3 ab)
--   5 in einer Reihe  -> Prisma (mit einem Stein getauscht: räumt alle Steine dieser Farbe ab)
-- Modi: "moves" (30 Züge) und "time" (2 Minuten).
local GemRush = {}
addonTable.GemRushGame = GemRush

local GAME_ID = "gemrush"

-- Spielfeld
local COLS = 8
local ROWS = 8
local CELL = 42
local PIXEL = 4                 -- Steine sind 9x9-Pixelgrafiken
local GEM_OFFSET = (CELL - 9 * PIXEL) / 2
local FIELD_WIDTH = 348
local FIELD_HEIGHT = 446
local FIELD_BORDER = 2
local BOARD_TOP = 46
local COLOR_COUNT = 6

-- Ablauf
local MOVE_LIMIT = 30
local TIME_LIMIT = 120
local DRAG_DISTANCE = 16
local HINT_DELAY = 6
local POINTS_PER_GEM = 10
local MAX_SHUFFLE_TRIES = 100

-- Animationen
local SWAP_SECONDS = 0.16
local FALL_GRAVITY = 2600       -- Pixel/s²
local MAX_FALL_SPEED = 1400
local BOUNCE_MIN_SPEED = 350    -- ab dieser Aufprallgeschwindigkeit federt ein Stein kurz zurück
local BOUNCE_FACTOR = 0.18
local CLEAR_SECONDS = 0.28      -- Steine blähen sich kurz auf und schrumpfen dann weg
local CLEAR_GROW_PART = 0.3
local CLEAR_GROW_SCALE = 1.3
local INTRO_COLUMN_DELAY = 0.035
local INTRO_ROW_DELAY = 0.025
local POP_IN_SECONDS = 0.3      -- Erscheinen nach dem Mischen
local SELECT_PULSE = 0.08
local HINT_PULSE = 0.14
local PARTICLES_PER_GEM = 6
local PARTICLE_POOL_SIZE = 320
local PARTICLE_SECONDS = 0.55
local PARTICLE_GRAVITY = 700
local POPUP_SECONDS = 0.9
local POPUP_RISE = 34
local BEAM_SECONDS = 0.35
local SHOCKWAVE_SECONDS = 0.4
local FLASH_SECONDS = 0.35
local SHAKE_SECONDS = 0.25
local SHAKE_STRENGTH = 4
local MESSAGE_SECONDS = 1.2
local MESSAGE_POP_SECONDS = 0.15

-- Darstellung
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local Sounds = addonTable.FlightSounds
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

local GEM_COLORS = {
    { 0.92, 0.2, 0.22 },        -- Rubin
    { 1.0, 0.58, 0.12 },        -- Bernstein
    { 1.0, 0.88, 0.2 },         -- Topas
    { 0.25, 0.8, 0.35 },        -- Smaragd
    { 0.2, 0.55, 1.0 },         -- Saphir
    { 0.72, 0.35, 0.95 },       -- Amethyst
}

-- Jede Farbe hat eine eigene Form, damit man die Steine auch ohne Farbsehen unterscheiden kann.
-- Alle Formen haben pro Zeile genau einen zusammenhängenden Abschnitt (eine Textur pro Zeile).
local GEM_SHAPES = {
    { "....X....", "...XXX...", "..XXXXX..", ".XXXXXXX.", "XXXXXXXXX", ".XXXXXXX.", "..XXXXX..", "...XXX...", "....X...." },
    { "...XXX...", ".XXXXXXX.", ".XXXXXXX.", "XXXXXXXXX", "XXXXXXXXX", "XXXXXXXXX", ".XXXXXXX.", ".XXXXXXX.", "...XXX..." },
    { ".........", ".XXXXXXX.", ".XXXXXXX.", ".XXXXXXX.", ".XXXXXXX.", ".XXXXXXX.", ".XXXXXXX.", ".XXXXXXX.", "........." },
    { "....X....", "....X....", "...XXX...", "...XXX...", "..XXXXX..", "..XXXXX..", ".XXXXXXX.", ".XXXXXXX.", "XXXXXXXXX" },
    { "XXXXXXXXX", "XXXXXXXXX", "XXXXXXXXX", "XXXXXXXXX", ".XXXXXXX.", ".XXXXXXX.", "..XXXXX..", "...XXX...", "....X...." },
    { "XXXXXXXXX", ".XXXXXXX.", "..XXXXX..", "...XXX...", "....X....", "...XXX...", "..XXXXX..", ".XXXXXXX.", "XXXXXXXXX" },
}
local PRISM_SHAPE = 2

local function ParseShape(lines)
    local runs = {}
    for row, line in ipairs(lines) do
        local first = line:find("X", 1, true)
        if first then
            local last = first
            while line:sub(last + 1, last + 1) == "X" do
                last = last + 1
            end
            runs[row] = { start = first, length = last - first + 1 }
        end
    end
    return runs
end

local SHAPE_RUNS = {}
for index, lines in ipairs(GEM_SHAPES) do
    SHAPE_RUNS[index] = ParseShape(lines)
end

-- Darstellung
local root
local border
local board
local fxLayer
local scoreText
local limitText
local recordText
local messageFrame
local messageText
local selectionFrame
local hintFrame
local flashTexture
local overlay
local overlayTitle
local overlayText
local overlayButton
local viewPool = {}
local particles = {}
local nextParticle = 1
local popups = {}
local beams = {}
local shockwaves = {}

-- Zustand
local state = "idle"            -- idle | running | paused | over
local phase = "input"           -- input | swap | swapback | clear | fall
local mode = "moves"
local grid = {}
local score = 0
local displayedScore = 0
local movesLeft = MOVE_LIMIT
local timeLeft = TIME_LIMIT
local cascade = 0
local bestCascade = 0
local swapPair
local clearTimer = 0
local selected
local press
local hintMove
local idleTimer = 0
local messageTimer = 0
local flashTimer = 0
local shakeTimer = 0
local shownLimit
local resultSaved = false

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

local function FormatTime(seconds)
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

local function Key(col, row)
    return col * 100 + row
end

local function FromKey(key)
    return math.floor(key / 100), key % 100
end

local function EaseInOut(progress)
    if progress < 0.5 then
        return 2 * progress * progress
    end
    return 1 - (-2 * progress + 2) ^ 2 / 2
end

local function GetHighscore()
    return addonTable.Leaderboard.GetPersonalBest(GAME_ID, mode)
end

local function SaveResult()
    if resultSaved then
        return false
    end
    resultSaved = true
    return addonTable.Leaderboard.SubmitScore(GAME_ID, mode, score, bestCascade)
end

local function ShowMessage(text)
    messageText:SetText(text)
    messageFrame:SetAlpha(1)
    messageTimer = MESSAGE_SECONDS
end

local function CreateText(parent, size, flags)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, flags or "")
    text:SetTextColor(1, 1, 1)
    return text
end

-- ---------------------------------------------------------------------------
-- Effekte: Partikel, Punkte-Popups, Strahlen, Druckwellen, Blitz, Wackeln
-- ---------------------------------------------------------------------------

local function SpawnParticle(x, y, color)
    local particle = particles[nextParticle]
    if not particle then
        particle = { texture = fxLayer:CreateTexture(nil, "ARTWORK", nil, 2) }
        particles[nextParticle] = particle
    end
    nextParticle = nextParticle % PARTICLE_POOL_SIZE + 1

    local angle = math.random() * math.pi * 2
    local speed = 80 + math.random() * 160
    particle.x, particle.y = x, y
    particle.vx = math.cos(angle) * speed
    particle.vy = math.sin(angle) * speed - 120
    particle.life = PARTICLE_SECONDS * (0.7 + math.random() * 0.3)
    particle.maxLife = particle.life
    particle.size = 4 + math.random() * 3
    particle.texture:SetColorTexture(color[1], color[2], color[3], 1)
    particle.texture:Show()
end

local function SpawnBurst(gem)
    local color = GEM_COLORS[gem.color] or GEM_COLORS[1]
    local x, y = gem.x + CELL / 2, gem.y + CELL / 2
    for _ = 1, PARTICLES_PER_GEM do
        if gem.special == "prism" then
            color = GEM_COLORS[math.random(COLOR_COUNT)]
        end
        SpawnParticle(x, y, color)
    end
end

local function SpawnPopup(text, x, y)
    local popup
    for _, candidate in ipairs(popups) do
        if candidate.life <= 0 then
            popup = candidate
            break
        end
    end
    if not popup then
        popup = { text = CreateText(fxLayer, 16, "OUTLINE"), life = 0 }
        table.insert(popups, popup)
    end
    popup.x, popup.y = x, y
    popup.life = POPUP_SECONDS
    popup.text:SetText(text)
    popup.text:Show()
end

local function AcquireEffect(pool, create)
    for _, effect in ipairs(pool) do
        if effect.life <= 0 then
            return effect
        end
    end
    local effect = create()
    effect.life = 0
    table.insert(pool, effect)
    return effect
end

local function SpawnBeam(horizontal, col, row, color)
    local beam = AcquireEffect(beams, function()
        return { texture = fxLayer:CreateTexture(nil, "ARTWORK", nil, 1) }
    end)
    beam.horizontal = horizontal
    beam.centerX = (col - 0.5) * CELL
    beam.centerY = (row - 0.5) * CELL
    beam.color = color
    beam.life = BEAM_SECONDS
    beam.texture:Show()
end

local function SpawnShockwave(col, row)
    local wave = AcquireEffect(shockwaves, function()
        local frame = CreateFrame("Frame", nil, fxLayer, "BackdropTemplate")
        frame:SetBackdrop({ edgeFile = WHITE, edgeSize = 3 })
        return { frame = frame }
    end)
    wave.centerX = (col - 0.5) * CELL
    wave.centerY = (row - 0.5) * CELL
    wave.life = SHOCKWAVE_SECONDS
    wave.frame:Show()
end

local function SpawnSpecialEffect(gem, col, row)
    local color = GEM_COLORS[gem.color] or GEM_COLORS[1]
    if gem.special == "hline" then
        SpawnBeam(true, col, row, color)
    elseif gem.special == "vline" then
        SpawnBeam(false, col, row, color)
    elseif gem.special == "bomb" then
        SpawnShockwave(col, row)
    elseif gem.special == "prism" then
        flashTimer = FLASH_SECONDS
    end
    shakeTimer = SHAKE_SECONDS
end

local function UpdateEffects(elapsed)
    for _, particle in ipairs(particles) do
        if particle.life and particle.life > 0 then
            particle.life = particle.life - elapsed
            if particle.life <= 0 then
                particle.texture:Hide()
            else
                particle.vy = particle.vy + PARTICLE_GRAVITY * elapsed
                particle.x = particle.x + particle.vx * elapsed
                particle.y = particle.y + particle.vy * elapsed
                local remaining = particle.life / particle.maxLife
                local size = math.max(1, particle.size * remaining)
                particle.texture:SetSize(size, size)
                particle.texture:SetPoint("CENTER", board, "TOPLEFT", particle.x, -particle.y)
                particle.texture:SetAlpha(remaining)
            end
        end
    end

    for _, popup in ipairs(popups) do
        if popup.life > 0 then
            popup.life = popup.life - elapsed
            if popup.life <= 0 then
                popup.text:Hide()
            else
                local progress = 1 - popup.life / POPUP_SECONDS
                popup.text:SetPoint("CENTER", board, "TOPLEFT", popup.x, -(popup.y - POPUP_RISE * progress))
                popup.text:SetAlpha(math.min(1, popup.life / (POPUP_SECONDS * 0.4)))
            end
        end
    end

    for _, beam in ipairs(beams) do
        if beam.life > 0 then
            beam.life = beam.life - elapsed
            if beam.life <= 0 then
                beam.texture:Hide()
            else
                local remaining = beam.life / BEAM_SECONDS
                local thickness = math.max(1, CELL * 0.8 * remaining)
                local texture = beam.texture
                texture:ClearAllPoints()
                if beam.horizontal then
                    texture:SetSize(COLS * CELL, thickness)
                    texture:SetPoint("CENTER", board, "TOPLEFT", COLS * CELL / 2, -beam.centerY)
                else
                    texture:SetSize(thickness, ROWS * CELL)
                    texture:SetPoint("CENTER", board, "TOPLEFT", beam.centerX, -ROWS * CELL / 2)
                end
                -- Erst weiß, dann in der Farbe des Steins ausklingend
                local white = remaining
                texture:SetColorTexture(
                    beam.color[1] + (1 - beam.color[1]) * white,
                    beam.color[2] + (1 - beam.color[2]) * white,
                    beam.color[3] + (1 - beam.color[3]) * white,
                    0.9 * remaining)
            end
        end
    end

    for _, wave in ipairs(shockwaves) do
        if wave.life > 0 then
            wave.life = wave.life - elapsed
            if wave.life <= 0 then
                wave.frame:Hide()
            else
                local progress = 1 - wave.life / SHOCKWAVE_SECONDS
                local size = CELL + CELL * 2.4 * progress
                wave.frame:SetSize(size, size)
                wave.frame:SetPoint("CENTER", board, "TOPLEFT", wave.centerX, -wave.centerY)
                wave.frame:SetBackdropBorderColor(1, 0.85, 0.4, 1 - progress)
            end
        end
    end

    if flashTimer > 0 then
        flashTimer = math.max(0, flashTimer - elapsed)
        flashTexture:SetAlpha(0.5 * flashTimer / FLASH_SECONDS)
        flashTexture:SetShown(flashTimer > 0)
    end

    -- Das Brett wackelt kurz bei Spezialsteinen und langen Kombos.
    local shakeX, shakeY = 0, 0
    if shakeTimer > 0 then
        shakeTimer = math.max(0, shakeTimer - elapsed)
        local strength = SHAKE_STRENGTH * shakeTimer / SHAKE_SECONDS
        shakeX = (math.random() * 2 - 1) * strength
        shakeY = (math.random() * 2 - 1) * strength
    end
    board:SetPoint("TOP", border, "TOP", shakeX, -(FIELD_BORDER + BOARD_TOP) + shakeY)

    if messageTimer > 0 then
        messageTimer = math.max(0, messageTimer - elapsed)
        messageFrame:SetAlpha(math.min(1, messageTimer / 0.4))
        local popProgress = (messageTimer - (MESSAGE_SECONDS - MESSAGE_POP_SECONDS)) / MESSAGE_POP_SECONDS
        messageFrame:SetScale(1 + 0.5 * math.max(0, popProgress))
    end
end

local function ClearEffects()
    for _, particle in ipairs(particles) do
        particle.life = 0
        particle.texture:Hide()
    end
    for _, popup in ipairs(popups) do
        popup.life = 0
        popup.text:Hide()
    end
    for _, beam in ipairs(beams) do
        beam.life = 0
        beam.texture:Hide()
    end
    for _, wave in ipairs(shockwaves) do
        wave.life = 0
        wave.frame:Hide()
    end
    flashTimer, shakeTimer, messageTimer = 0, 0, 0
    flashTexture:Hide()
    messageFrame:SetAlpha(0)
end

-- ---------------------------------------------------------------------------
-- Steine
-- ---------------------------------------------------------------------------

-- Die Grafik liegt in einem mittig verankerten Innen-Frame. So lässt sie sich um ihre Mitte
-- skalieren, ohne dass sich die Position verschiebt.
local function CreateGemView()
    local view = CreateFrame("Frame", nil, board)
    view:SetSize(CELL, CELL)
    local inner = CreateFrame("Frame", nil, view)
    inner:SetSize(CELL, CELL)
    inner:SetPoint("CENTER")
    view.inner = inner
    view.scale = 1

    view.rows = {}
    for row = 1, 9 do
        view.rows[row] = inner:CreateTexture(nil, "ARTWORK", nil, 1)
    end

    view.shine = inner:CreateTexture(nil, "ARTWORK", nil, 3)
    view.shine:SetSize(PIXEL, PIXEL)
    view.shine:SetColorTexture(1, 1, 1, 0.75)

    view.stripeH = inner:CreateTexture(nil, "ARTWORK", nil, 4)
    view.stripeH:SetSize(CELL - 6, 4)
    view.stripeH:SetPoint("CENTER")
    view.stripeH:SetColorTexture(1, 1, 1, 0.9)

    view.stripeV = inner:CreateTexture(nil, "ARTWORK", nil, 4)
    view.stripeV:SetSize(4, CELL - 6)
    view.stripeV:SetPoint("CENTER")
    view.stripeV:SetColorTexture(1, 1, 1, 0.9)

    view.bombRing = inner:CreateTexture(nil, "ARTWORK", nil, 4)
    view.bombRing:SetSize(16, 16)
    view.bombRing:SetPoint("CENTER")
    view.bombRing:SetColorTexture(1, 1, 1, 0.95)

    view.bombCore = inner:CreateTexture(nil, "ARTWORK", nil, 5)
    view.bombCore:SetSize(10, 10)
    view.bombCore:SetPoint("CENTER")
    view.bombCore:SetColorTexture(0.08, 0.08, 0.1, 1)

    return view
end

local function SetGemScale(gem, scale)
    scale = math.max(0.01, scale)
    if math.abs(gem.view.scale - scale) > 0.002 then
        gem.view.scale = scale
        gem.view.inner:SetScale(scale)
    end
end

local function ColorPrismRows(gem, shift)
    gem.prismShift = shift
    for row = 1, 9 do
        local color = GEM_COLORS[(row - 1 + shift) % COLOR_COUNT + 1]
        gem.view.rows[row]:SetColorTexture(color[1], color[2], color[3], 1)
    end
end

-- Zeilen werden nach unten etwas dunkler, das gibt den Steinen Tiefe. Das Prisma ist bunt.
local function ApplyGemLook(gem)
    local view = gem.view
    local isPrism = gem.special == "prism"
    local runs = SHAPE_RUNS[isPrism and PRISM_SHAPE or gem.color]
    local base = GEM_COLORS[gem.color] or GEM_COLORS[1]

    for row = 1, 9 do
        local texture = view.rows[row]
        local run = runs[row]
        if run then
            texture:SetSize(run.length * PIXEL, PIXEL)
            texture:SetPoint("TOPLEFT", view.inner, "TOPLEFT",
                GEM_OFFSET + (run.start - 1) * PIXEL, -(GEM_OFFSET + (row - 1) * PIXEL))
            local shade = 1.15 - row * 0.05
            texture:SetColorTexture(math.min(1, base[1] * shade), math.min(1, base[2] * shade),
                math.min(1, base[3] * shade), 1)
            texture:Show()
        else
            texture:Hide()
        end
    end
    if isPrism then
        ColorPrismRows(gem, 0)
    end

    -- Glanzpunkt oben links in der Form
    local shineRow = runs[2] and 2 or 3
    view.shine:SetPoint("TOPLEFT", view.inner, "TOPLEFT",
        GEM_OFFSET + runs[shineRow].start * PIXEL, -(GEM_OFFSET + shineRow * PIXEL))

    view.stripeH:SetShown(gem.special == "hline")
    view.stripeV:SetShown(gem.special == "vline")
    view.bombRing:SetShown(gem.special == "bomb")
    view.bombCore:SetShown(gem.special == "bomb")
end

local function NewGem(color, col, row, startY, delay)
    local view = table.remove(viewPool) or CreateGemView()
    view:SetAlpha(1)
    view:Show()
    local gem = {
        color = color,
        col = col,
        row = row,
        x = (col - 1) * CELL,
        y = startY or (row - 1) * CELL,
        vy = 0,
        delay = delay or 0,
        popIn = 0,
        view = view,
    }
    SetGemScale(gem, 1)
    ApplyGemLook(gem)
    return gem
end

local function ReleaseGem(gem)
    gem.view:Hide()
    table.insert(viewPool, gem.view)
    gem.view = nil
end

-- ---------------------------------------------------------------------------
-- Treffer suchen
-- ---------------------------------------------------------------------------

local function ColorAt(col, row)
    local gem = grid[col] and grid[col][row]
    if not gem or gem.special == "prism" then
        return nil
    end
    return gem.color
end

local function FindRuns()
    local runs = {}
    for row = 1, ROWS do
        local col = 1
        while col <= COLS do
            local color = ColorAt(col, row)
            local runEnd = col
            if color then
                while runEnd < COLS and ColorAt(runEnd + 1, row) == color do
                    runEnd = runEnd + 1
                end
                if runEnd - col >= 2 then
                    local cells = {}
                    for c = col, runEnd do
                        table.insert(cells, Key(c, row))
                    end
                    table.insert(runs, { dir = "h", cells = cells, color = color })
                end
            end
            col = runEnd + 1
        end
    end
    for col = 1, COLS do
        local row = 1
        while row <= ROWS do
            local color = ColorAt(col, row)
            local runEnd = row
            if color then
                while runEnd < ROWS and ColorAt(col, runEnd + 1) == color do
                    runEnd = runEnd + 1
                end
                if runEnd - row >= 2 then
                    local cells = {}
                    for r = row, runEnd do
                        table.insert(cells, Key(col, r))
                    end
                    table.insert(runs, { dir = "v", cells = cells, color = color })
                end
            end
            row = runEnd + 1
        end
    end
    return runs
end

local function CreatesMatchAt(col, row)
    local color = ColorAt(col, row)
    if not color then
        return false
    end
    local horizontal = 1
    local c = col - 1
    while c >= 1 and ColorAt(c, row) == color do
        horizontal = horizontal + 1
        c = c - 1
    end
    c = col + 1
    while c <= COLS and ColorAt(c, row) == color do
        horizontal = horizontal + 1
        c = c + 1
    end
    if horizontal >= 3 then
        return true
    end

    local vertical = 1
    local r = row - 1
    while r >= 1 and ColorAt(col, r) == color do
        vertical = vertical + 1
        r = r - 1
    end
    r = row + 1
    while r <= ROWS and ColorAt(col, r) == color do
        vertical = vertical + 1
        r = r + 1
    end
    return vertical >= 3
end

local function FindPossibleMove()
    for col = 1, COLS do
        for row = 1, ROWS do
            for _, delta in ipairs({ { 1, 0 }, { 0, 1 } }) do
                local otherCol, otherRow = col + delta[1], row + delta[2]
                if otherCol <= COLS and otherRow <= ROWS then
                    local a, b = grid[col][row], grid[otherCol][otherRow]
                    -- Prismen und zwei benachbarte Spezialsteine sind immer ein gültiger Zug.
                    if a.special == "prism" or b.special == "prism" or (a.special and b.special) then
                        return { col, row, otherCol, otherRow }
                    end
                    grid[col][row], grid[otherCol][otherRow] = b, a
                    local found = CreatesMatchAt(col, row) or CreatesMatchAt(otherCol, otherRow)
                    grid[col][row], grid[otherCol][otherRow] = a, b
                    if found then
                        return { col, row, otherCol, otherRow }
                    end
                end
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Abräumen
-- ---------------------------------------------------------------------------

local function MostCommonColor()
    local counts = {}
    local best, bestCount = 1, -1
    for col = 1, COLS do
        for row = 1, ROWS do
            local color = ColorAt(col, row)
            if color then
                counts[color] = (counts[color] or 0) + 1
                if counts[color] > bestCount then
                    best, bestCount = color, counts[color]
                end
            end
        end
    end
    return best
end

-- Räumt die markierten Felder ab. Getroffene Spezialsteine lösen dabei ihre Wirkung aus,
-- was wieder weitere Spezialsteine treffen kann.
local function ClearCells(toClear, protected, sound)
    local queue = {}
    for key in pairs(toClear) do
        table.insert(queue, key)
    end

    local function Add(col, row)
        if col < 1 or col > COLS or row < 1 or row > ROWS then
            return
        end
        local key = Key(col, row)
        if not toClear[key] and not protected[key] then
            toClear[key] = true
            table.insert(queue, key)
        end
    end

    local triggeredSpecial = false
    while #queue > 0 do
        local col, row = FromKey(table.remove(queue))
        local gem = grid[col][row]
        if gem and gem.special and not gem.triggered then
            gem.triggered = true
            triggeredSpecial = true
            SpawnSpecialEffect(gem, col, row)
            if gem.special == "hline" then
                for c = 1, COLS do
                    Add(c, row)
                end
            elseif gem.special == "vline" then
                for r = 1, ROWS do
                    Add(col, r)
                end
            elseif gem.special == "bomb" then
                for c = col - 1, col + 1 do
                    for r = row - 1, row + 1 do
                        Add(c, r)
                    end
                end
            elseif gem.special == "prism" then
                local color = MostCommonColor()
                for c = 1, COLS do
                    for r = 1, ROWS do
                        if ColorAt(c, r) == color then
                            Add(c, r)
                        end
                    end
                end
            end
        end
    end

    local cleared = 0
    local sumX, sumY = 0, 0
    for key in pairs(toClear) do
        local col, row = FromKey(key)
        local gem = grid[col][row]
        if gem and not gem.removing then
            gem.removing = true
            cleared = cleared + 1
            sumX = sumX + gem.x + CELL / 2
            sumY = sumY + gem.y + CELL / 2
            SpawnBurst(gem)
        end
    end

    local points = cleared * POINTS_PER_GEM * math.max(1, cascade)
    score = score + points
    if cleared > 0 then
        SpawnPopup("+" .. FormatNumber(points), sumX / cleared, sumY / cleared)
    end

    if sound then
        Sounds.Play(sound)
    elseif triggeredSpecial then
        Sounds.Play("specialTriggered")
    elseif cascade >= 3 then
        Sounds.Play("multiClear")
    else
        Sounds.Play("hit")
    end
    if cascade >= 2 then
        ShowMessage("Kombo x" .. cascade .. "!")
        if cascade >= 3 then
            shakeTimer = SHAKE_SECONDS
        end
    end

    phase = "clear"
    clearTimer = CLEAR_SECONDS
end

-- Wählt das Feld, an dem ein neuer Spezialstein entsteht: bevorzugt der gerade getauschte Stein.
local function PickPivot(run, used)
    if swapPair then
        for _, gem in ipairs(swapPair) do
            local key = Key(gem.col, gem.row)
            for _, cell in ipairs(run.cells) do
                if cell == key and not used[key] and not gem.special then
                    return key
                end
            end
        end
    end
    local middle = math.ceil(#run.cells / 2)
    for offset = 0, #run.cells - 1 do
        local index = (middle + offset - 1) % #run.cells + 1
        local key = run.cells[index]
        local col, row = FromKey(key)
        if not used[key] and not grid[col][row].special then
            return key
        end
    end
    return nil
end

local function ResolveRuns(runs)
    local toClear = {}
    local membership = {}
    for _, run in ipairs(runs) do
        for _, key in ipairs(run.cells) do
            toClear[key] = true
            membership[key] = membership[key] or { color = run.color }
            membership[key][run.dir] = true
        end
    end

    -- Neue Spezialsteine: Fünfer vor Vierer vor L/T-Kreuzungen.
    table.sort(runs, function(a, b)
        return #a.cells > #b.cells
    end)
    local creations = {}
    local used = {}
    for _, run in ipairs(runs) do
        if #run.cells >= 4 then
            local key = PickPivot(run, used)
            if key then
                used[key] = true
                local special = #run.cells >= 5 and "prism" or (run.dir == "h" and "hline" or "vline")
                table.insert(creations, { key = key, special = special, color = run.color })
            end
        end
    end
    for key, member in pairs(membership) do
        local col, row = FromKey(key)
        if member.h and member.v and not used[key] and not grid[col][row].special then
            used[key] = true
            table.insert(creations, { key = key, special = "bomb", color = member.color })
        end
    end

    for _, creation in ipairs(creations) do
        toClear[creation.key] = nil
    end
    ClearCells(toClear, used)

    -- Der neue Spezialstein erscheint mit einem kleinen Aufploppen.
    for _, creation in ipairs(creations) do
        local col, row = FromKey(creation.key)
        local gem = grid[col][row]
        gem.special = creation.special
        gem.color = creation.color
        gem.triggered = nil
        gem.popIn = POP_IN_SECONDS
        ApplyGemLook(gem)
    end
    if #creations > 0 then
        Sounds.Play("specialCreated")
    end
end

local function IsLine(gem)
    return gem.special == "hline" or gem.special == "vline"
end

-- Zwei Spezialsteine miteinander getauscht. Beide werden verbraucht und lösen gemeinsam eine
-- stärkere Wirkung aus, zentriert auf den Stein, den der Spieler bewegt hat:
--   Blitz + Blitz    -> Zeile und Spalte (Kreuz)
--   Blitz + Bombe    -> drei Zeilen und drei Spalten
--   Bombe + Bombe    -> 5x5
--   Prisma + Blitz   -> alle Steine dieser Farbe werden zu Blitzsteinen und zünden
--   Prisma + Bombe   -> alle Steine dieser Farbe werden zu Bomben und zünden
--   Prisma + Prisma  -> das ganze Brett
local function ResolveSpecialCombo(a, b)
    local col, row = a.col, a.row
    local toClear = {
        [Key(a.col, a.row)] = true,
        [Key(b.col, b.row)] = true,
    }
    a.triggered = true
    b.triggered = true
    shakeTimer = SHAKE_SECONDS

    local function AddArea(fromCol, toCol, fromRow, toRow)
        for c = math.max(1, fromCol), math.min(COLS, toCol) do
            for r = math.max(1, fromRow), math.min(ROWS, toRow) do
                toClear[Key(c, r)] = true
            end
        end
    end

    local prism, other
    if a.special == "prism" then
        prism, other = a, b
    elseif b.special == "prism" then
        prism, other = b, a
    end

    if prism and other.special == "prism" then
        flashTimer = FLASH_SECONDS
        AddArea(1, COLS, 1, ROWS)
        ShowMessage("Alles weg!")
    elseif prism then
        -- Alle normalen Steine in der Farbe des anderen Spezialsteins werden umgewandelt.
        -- Sie bleiben ungezündet, damit ClearCells ihre Wirkung auslöst.
        flashTimer = FLASH_SECONDS
        for c = 1, COLS do
            for r = 1, ROWS do
                local gem = grid[c][r]
                if gem.color == other.color and not gem.special then
                    if IsLine(other) then
                        gem.special = math.random() < 0.5 and "hline" or "vline"
                    else
                        gem.special = "bomb"
                    end
                    ApplyGemLook(gem)
                    toClear[Key(c, r)] = true
                end
            end
        end
        ShowMessage("Super-Kombo!")
    elseif IsLine(a) and IsLine(b) then
        AddArea(1, COLS, row, row)
        AddArea(col, col, 1, ROWS)
        SpawnBeam(true, col, row, GEM_COLORS[a.color])
        SpawnBeam(false, col, row, GEM_COLORS[b.color])
        ShowMessage("Kreuz!")
    elseif IsLine(a) or IsLine(b) then
        AddArea(1, COLS, row - 1, row + 1)
        AddArea(col - 1, col + 1, 1, ROWS)
        local line = IsLine(a) and a or b
        for offset = -1, 1 do
            SpawnBeam(true, col, row + offset, GEM_COLORS[line.color])
            SpawnBeam(false, col + offset, row, GEM_COLORS[line.color])
        end
        SpawnShockwave(col, row)
        ShowMessage("Super-Kombo!")
    else
        AddArea(col - 2, col + 2, row - 2, row + 2)
        SpawnShockwave(col, row)
        SpawnShockwave(b.col, b.row)
        ShowMessage("Mega-Bombe!")
    end

    ClearCells(toClear, {}, "superCombo")
end

-- Prisma getauscht: räumt alle Steine der Farbe des anderen Steins ab (zwei Prismen: alles).
local function ResolvePrismSwap(a, b)
    local prism, other = a, b
    if a.special ~= "prism" then
        prism, other = b, a
    end

    local toClear = { [Key(prism.col, prism.row)] = true }
    prism.triggered = true
    flashTimer = FLASH_SECONDS
    shakeTimer = SHAKE_SECONDS
    if other.special == "prism" then
        other.triggered = true
        for col = 1, COLS do
            for row = 1, ROWS do
                toClear[Key(col, row)] = true
            end
        end
    else
        for col = 1, COLS do
            for row = 1, ROWS do
                if ColorAt(col, row) == other.color then
                    toClear[Key(col, row)] = true
                end
            end
        end
    end
    ClearCells(toClear, {}, "superCombo")
end

local function ApplyGravity()
    for col = 1, COLS do
        local writeRow = ROWS
        for row = ROWS, 1, -1 do
            local gem = grid[col][row]
            if gem then
                if row ~= writeRow then
                    grid[col][writeRow] = gem
                    grid[col][row] = nil
                    gem.row = writeRow
                end
                writeRow = writeRow - 1
            end
        end
        -- Neue Steine starten oberhalb des Bretts und fallen hinein.
        local spawnCount = writeRow
        for row = writeRow, 1, -1 do
            grid[col][row] = NewGem(math.random(COLOR_COUNT), col, row, (row - 1 - spawnCount) * CELL)
        end
    end
end

local function RemoveClearedGems()
    for col = 1, COLS do
        for row = 1, ROWS do
            local gem = grid[col][row]
            if gem and gem.removing then
                ReleaseGem(gem)
                grid[col][row] = nil
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Spielablauf
-- ---------------------------------------------------------------------------

local FinishRound

-- Neue Farben für alle normalen Steine, bis es keine fertigen Treffer, aber einen Zug gibt.
local function ShuffleBoard()
    for _ = 1, MAX_SHUFFLE_TRIES do
        for col = 1, COLS do
            for row = 1, ROWS do
                local gem = grid[col][row]
                if not gem.special then
                    gem.color = math.random(COLOR_COUNT)
                end
            end
        end
        if #FindRuns() == 0 and FindPossibleMove() then
            break
        end
    end
    for col = 1, COLS do
        for row = 1, ROWS do
            local gem = grid[col][row]
            ApplyGemLook(gem)
            gem.popIn = POP_IN_SECONDS + (col + row) * 0.02
        end
    end
end

local function EndTurn()
    cascade = 0
    swapPair = nil
    if mode == "moves" and movesLeft <= 0 then
        FinishRound("KEINE ZÜGE MEHR")
        return
    end
    if mode == "time" and timeLeft <= 0 then
        FinishRound("ZEIT UM!")
        return
    end

    hintMove = FindPossibleMove()
    if not hintMove then
        ShuffleBoard()
        hintMove = FindPossibleMove()
        ShowMessage("Neu gemischt!")
        Sounds.Play("shuffle")
    end
    idleTimer = 0
    phase = "input"
end

-- Tauscht zwei Steine im Raster und lässt sie weich an ihren neuen Platz gleiten.
local function SwapGems(a, b)
    grid[a.col][a.row], grid[b.col][b.row] = b, a
    a.col, b.col = b.col, a.col
    a.row, b.row = b.row, a.row
    for _, gem in ipairs({ a, b }) do
        gem.tween = {
            fromX = gem.x,
            fromY = gem.y,
            toX = (gem.col - 1) * CELL,
            toY = (gem.row - 1) * CELL,
            time = 0,
        }
    end
end

local function TrySwap(col1, row1, col2, row2)
    if math.abs(col1 - col2) + math.abs(row1 - row2) ~= 1 then
        return
    end
    local a, b = grid[col1][row1], grid[col2][row2]
    SwapGems(a, b)
    swapPair = { a, b }
    selected = nil
    hintFrame:Hide()
    phase = "swap"
end

local function OnSwapFinished()
    local a, b = swapPair[1], swapPair[2]
    if a.special and b.special then
        movesLeft = movesLeft - 1
        cascade = 1
        ResolveSpecialCombo(a, b)
        return
    end
    if a.special == "prism" or b.special == "prism" then
        movesLeft = movesLeft - 1
        cascade = 1
        ResolvePrismSwap(a, b)
        return
    end

    local runs = FindRuns()
    if #runs > 0 then
        movesLeft = movesLeft - 1
        cascade = 1
        ResolveRuns(runs)
    else
        SwapGems(a, b)
        phase = "swapback"
        Sounds.Play("swapFail")
    end
end

local function OnFallFinished()
    local runs = FindRuns()
    if #runs > 0 then
        cascade = cascade + 1
        bestCascade = math.max(bestCascade, cascade)
        ResolveRuns(runs)
    else
        EndTurn()
    end
end

-- Bewegt alle Steine: Tausch als weiche Gleitbewegung, Fallen mit Schwerkraft und kleinem
-- Abprallen. Gibt zurück, ob alles still steht.
local function MoveGems(elapsed)
    local settled = true
    for col = 1, COLS do
        for row = 1, ROWS do
            local gem = grid[col][row]
            if gem and not gem.removing then
                if gem.delay > 0 then
                    gem.delay = gem.delay - elapsed
                    settled = false
                elseif gem.tween then
                    local tween = gem.tween
                    tween.time = tween.time + elapsed
                    local progress = math.min(1, tween.time / SWAP_SECONDS)
                    local eased = EaseInOut(progress)
                    gem.x = tween.fromX + (tween.toX - tween.fromX) * eased
                    gem.y = tween.fromY + (tween.toY - tween.fromY) * eased
                    if progress >= 1 then
                        gem.tween = nil
                    else
                        settled = false
                    end
                else
                    local targetY = (gem.row - 1) * CELL
                    gem.x = (gem.col - 1) * CELL
                    if gem.y < targetY or gem.vy ~= 0 then
                        gem.vy = math.min(MAX_FALL_SPEED, gem.vy + FALL_GRAVITY * elapsed)
                        gem.y = gem.y + gem.vy * elapsed
                        if gem.y >= targetY then
                            gem.y = targetY
                            if gem.vy > BOUNCE_MIN_SPEED then
                                gem.vy = -gem.vy * BOUNCE_FACTOR
                            else
                                gem.vy = 0
                            end
                        end
                        if gem.vy ~= 0 or gem.y ~= targetY then
                            settled = false
                        end
                    end
                end
            end
        end
    end
    return settled
end

local function UpdateGame(elapsed)
    if mode == "time" and timeLeft > 0 then
        timeLeft = math.max(0, timeLeft - elapsed)
    end

    local settled = MoveGems(elapsed)

    if phase == "input" then
        if mode == "time" and timeLeft <= 0 then
            FinishRound("ZEIT UM!")
            return
        end
        idleTimer = idleTimer + elapsed
    elseif phase == "swap" and settled then
        OnSwapFinished()
    elseif phase == "swapback" and settled then
        swapPair = nil
        phase = "input"
    elseif phase == "clear" then
        clearTimer = clearTimer - elapsed
        if clearTimer <= 0 then
            RemoveClearedGems()
            ApplyGravity()
            phase = "fall"
        end
    elseif phase == "fall" and settled then
        OnFallFinished()
    end
end

-- ---------------------------------------------------------------------------
-- Darstellung
-- ---------------------------------------------------------------------------

local function PlaceMarker(frame, col, row)
    frame:SetPoint("TOPLEFT", board, "TOPLEFT", (col - 1) * CELL, -(row - 1) * CELL)
end

local function IsAt(cell, gem)
    return cell and cell[1] == gem.col and cell[2] == gem.row
end

local function RenderGems(elapsed)
    local now = GetTime()
    local showHint = hintMove and phase == "input" and idleTimer >= HINT_DELAY
    local prismShift = math.floor(now * 10) % COLOR_COUNT
    local stripeAlpha = 0.6 + 0.4 * math.sin(now * 7)

    for col = 1, COLS do
        for row = 1, ROWS do
            local gem = grid[col][row]
            if gem then
                local view = gem.view
                view:SetPoint("TOPLEFT", board, "TOPLEFT", gem.x, -gem.y)

                local scale = 1
                if gem.removing then
                    -- Erst kurz aufblähen, dann schrumpfend verblassen.
                    local progress = 1 - math.max(0, clearTimer / CLEAR_SECONDS)
                    if progress < CLEAR_GROW_PART then
                        scale = 1 + (CLEAR_GROW_SCALE - 1) * progress / CLEAR_GROW_PART
                        view:SetAlpha(1)
                    else
                        local shrink = (progress - CLEAR_GROW_PART) / (1 - CLEAR_GROW_PART)
                        scale = CLEAR_GROW_SCALE * (1 - shrink)
                        view:SetAlpha(1 - shrink)
                    end
                elseif gem.popIn > 0 then
                    gem.popIn = math.max(0, gem.popIn - elapsed)
                    local progress = math.min(1, 1 - gem.popIn / POP_IN_SECONDS)
                    -- leicht über das Ziel hinaus, dann zurück
                    scale = progress < 0.7 and (progress / 0.7) * 1.15 or 1.15 - 0.15 * (progress - 0.7) / 0.3
                elseif phase == "input" and IsAt(selected, gem) then
                    scale = 1 + SELECT_PULSE * math.sin(now * 9)
                elseif showHint and (IsAt(hintMove, gem) or IsAt({ hintMove[3], hintMove[4] }, gem)) then
                    scale = 1 + HINT_PULSE * math.abs(math.sin(now * 5))
                end
                SetGemScale(gem, scale)

                if gem.special == "prism" and gem.prismShift ~= prismShift then
                    ColorPrismRows(gem, prismShift)
                elseif gem.special == "hline" then
                    view.stripeH:SetAlpha(stripeAlpha)
                elseif gem.special == "vline" then
                    view.stripeV:SetAlpha(stripeAlpha)
                end
            end
        end
    end

    if selected and phase == "input" then
        PlaceMarker(selectionFrame, selected[1], selected[2])
        selectionFrame:Show()
    else
        selectionFrame:Hide()
    end

    if showHint then
        PlaceMarker(hintFrame, hintMove[1], hintMove[2])
        hintFrame:SetAlpha(0.5 + 0.5 * math.sin(now * 6))
        hintFrame:Show()
    else
        hintFrame:Hide()
    end
end

local function RenderHud(elapsed)
    -- Die Punktzahl zählt sichtbar hoch statt zu springen.
    if displayedScore < score then
        displayedScore = math.min(score, displayedScore + math.max(1, (score - displayedScore) * elapsed * 10))
    end
    scoreText:SetText(FormatNumber(displayedScore))
    recordText:SetText("Rekord: " .. FormatNumber(math.max(GetHighscore(), score)))

    local limit = mode == "moves" and movesLeft or math.ceil(timeLeft)
    if limit ~= shownLimit then
        shownLimit = limit
        if mode == "moves" then
            limitText:SetText("Züge: " .. movesLeft)
        else
            limitText:SetText("Zeit: " .. FormatTime(limit))
        end
        local warning = (mode == "moves" and limit <= 5) or (mode == "time" and limit <= 10)
        if warning and limit > 0 and state == "running" then
            Sounds.Play("countdown")
        end
        limitText:SetTextColor(1, warning and 0.35 or 1, warning and 0.35 or 1)
    end
end

local function ShowOverlay(title, text, buttonText, onClick)
    overlayTitle:SetText(title)
    overlayText:SetText(text)
    overlayButton:SetText(buttonText)
    overlayButton:SetScript("OnClick", onClick)
    overlay:Show()
end

-- ---------------------------------------------------------------------------
-- Maus: Stein anklicken und Nachbarn anklicken, oder Stein in eine Richtung ziehen.
-- ---------------------------------------------------------------------------

local function GetCursorOnBoard()
    local x, y = GetCursorPosition()
    local scale = board:GetEffectiveScale()
    return x / scale - board:GetLeft(), board:GetTop() - y / scale
end

local function CellAt(x, y)
    local col, row = math.floor(x / CELL) + 1, math.floor(y / CELL) + 1
    if col < 1 or col > COLS or row < 1 or row > ROWS then
        return nil
    end
    return col, row
end

local function OnBoardMouseDown(button)
    if state ~= "running" or phase ~= "input" or button ~= "LeftButton" then
        return
    end
    local x, y = GetCursorOnBoard()
    local col, row = CellAt(x, y)
    if col then
        press = { col = col, row = row, x = x, y = y }
        idleTimer = 0
    end
end

local function OnBoardMouseUp(button)
    if button ~= "LeftButton" or not press then
        return
    end
    local current = press
    press = nil
    if state ~= "running" or phase ~= "input" then
        return
    end

    if selected and math.abs(selected[1] - current.col) + math.abs(selected[2] - current.row) == 1 then
        TrySwap(selected[1], selected[2], current.col, current.row)
    elseif selected and selected[1] == current.col and selected[2] == current.row then
        selected = nil
    else
        selected = { current.col, current.row }
        Sounds.Play("select")
    end
end

local function UpdatePress()
    if not IsMouseButtonDown("LeftButton") then
        press = nil
        return
    end
    local x, y = GetCursorOnBoard()
    local dx, dy = x - press.x, y - press.y
    if math.max(math.abs(dx), math.abs(dy)) < DRAG_DISTANCE then
        return
    end

    local col, row = press.col, press.row
    press = nil
    local targetCol, targetRow = col, row
    if math.abs(dx) > math.abs(dy) then
        targetCol = col + (dx > 0 and 1 or -1)
    else
        targetRow = row + (dy > 0 and 1 or -1)
    end
    if targetCol >= 1 and targetCol <= COLS and targetRow >= 1 and targetRow <= ROWS then
        TrySwap(col, row, targetCol, targetRow)
    end
end

-- ---------------------------------------------------------------------------
-- Aufbau
-- ---------------------------------------------------------------------------

local function CreateMarker(red, green, blue)
    local marker = CreateFrame("Frame", nil, board, "BackdropTemplate")
    marker:SetSize(CELL, CELL)
    marker:SetBackdrop({ edgeFile = WHITE, edgeSize = 2 })
    marker:SetBackdropBorderColor(red, green, blue, 1)
    marker:Hide()
    return marker
end

local function CreateField()
    border = CreateFrame("Frame", nil, root, "BackdropTemplate")
    border:SetSize(FIELD_WIDTH + FIELD_BORDER * 2, FIELD_HEIGHT + FIELD_BORDER * 2)
    border:SetPoint("TOP", root, "TOP", 0, -10)
    border:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = FIELD_BORDER })
    border:SetBackdropColor(0.06, 0.05, 0.1, 0.96)
    border:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)

    scoreText = CreateText(border, 18)
    scoreText:SetPoint("TOPLEFT", border, "TOPLEFT", 12, -14)

    limitText = CreateText(border, 13)
    limitText:SetPoint("TOP", border, "TOP", 0, -17)

    recordText = CreateText(border, 11)
    recordText:SetPoint("TOPRIGHT", border, "TOPRIGHT", -12, -18)
    recordText:SetTextColor(1, 0.82, 0.2)

    board = CreateFrame("Frame", nil, border)
    board:SetSize(COLS * CELL, ROWS * CELL)
    board:SetPoint("TOP", border, "TOP", 0, -(FIELD_BORDER + BOARD_TOP))
    board:EnableMouse(true)
    if board.SetClipsChildren then
        board:SetClipsChildren(true)
    end

    for col = 1, COLS do
        for row = 1, ROWS do
            local tile = board:CreateTexture(nil, "BACKGROUND")
            tile:SetSize(CELL - 2, CELL - 2)
            tile:SetPoint("TOPLEFT", board, "TOPLEFT", (col - 1) * CELL + 1, -((row - 1) * CELL + 1))
            local light = (col + row) % 2 == 0 and 0.13 or 0.1
            tile:SetColorTexture(light, light * 0.9, light * 1.4, 1)
        end
    end

    selectionFrame = CreateMarker(1, 1, 1)
    hintFrame = CreateMarker(1, 0.85, 0.2)
    selectionFrame:SetFrameLevel(board:GetFrameLevel() + 50)
    hintFrame:SetFrameLevel(board:GetFrameLevel() + 50)

    -- Effekte liegen über den Steinen, aber noch innerhalb des (abgeschnittenen) Bretts.
    fxLayer = CreateFrame("Frame", nil, board)
    fxLayer:SetAllPoints()
    fxLayer:SetFrameLevel(board:GetFrameLevel() + 60)

    flashTexture = fxLayer:CreateTexture(nil, "ARTWORK", nil, 0)
    flashTexture:SetAllPoints()
    flashTexture:SetColorTexture(1, 1, 1, 1)
    flashTexture:Hide()

    board:SetScript("OnMouseDown", function(_, button)
        OnBoardMouseDown(button)
    end)
    board:SetScript("OnMouseUp", function(_, button)
        OnBoardMouseUp(button)
    end)

    messageFrame = CreateFrame("Frame", nil, border)
    messageFrame:SetSize(FIELD_WIDTH, 30)
    messageFrame:SetPoint("CENTER", border, "BOTTOM", 0, 44)
    messageText = CreateText(messageFrame, 20, "OUTLINE")
    messageText:SetPoint("CENTER")
    messageText:SetTextColor(1, 0.84, 0.0)
    messageFrame:SetAlpha(0)

    local hint = CreateText(border, 10)
    hint:SetPoint("BOTTOM", border, "BOTTOM", 0, 10)
    hint:SetTextColor(0.6, 0.64, 0.72)
    hint:SetText("Stein ziehen oder zwei Nachbarn nacheinander anklicken")

    overlay = CreateFrame("Frame", nil, border)
    overlay:SetPoint("TOPLEFT", border, "TOPLEFT", FIELD_BORDER, -FIELD_BORDER)
    overlay:SetPoint("BOTTOMRIGHT", border, "BOTTOMRIGHT", -FIELD_BORDER, FIELD_BORDER)
    overlay:SetFrameLevel(board:GetFrameLevel() + 100)
    overlay:EnableMouse(true)
    local overlayBackground = overlay:CreateTexture(nil, "BACKGROUND")
    overlayBackground:SetAllPoints()
    overlayBackground:SetColorTexture(0, 0, 0, 0.75)

    overlayTitle = CreateText(overlay, 22)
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

function GemRush.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    CreateField()

    root:SetScript("OnHide", function()
        press = nil
    end)
    root:SetScript("OnUpdate", function(_, elapsed)
        if state == "paused" or state == "idle" then
            return
        end
        elapsed = math.min(elapsed, 0.1)
        if state == "running" then
            if press then
                UpdatePress()
            end
            UpdateGame(elapsed)
        end
        -- Effekte laufen auch nach dem Rundenende hinter dem Ergebnisfenster aus.
        if state == "running" or state == "over" then
            RenderGems(elapsed)
            RenderHud(elapsed)
            UpdateEffects(elapsed)
        end
    end)

    return root
end

-- ---------------------------------------------------------------------------
-- Schnittstelle für das Flugspiele-Menü
-- ---------------------------------------------------------------------------

FinishRound = function(title)
    state = "over"
    press = nil
    selected = nil
    selectionFrame:Hide()
    hintFrame:Hide()
    displayedScore = score

    local isRecord = SaveResult()
    Sounds.Play(isRecord and "record" or (mode == "time" and "timeUp" or "roundEnd"))
    local text = "Punkte: " .. FormatNumber(score) .. "\nBeste Kombo: x" .. math.max(1, bestCascade)
    if isRecord then
        text = text .. "\n\n|cffffd100Neuer Rekord!|r"
    end
    ShowOverlay(title, text, "Nochmal", function()
        GemRush.Start(mode)
    end)
end

-- Neues Brett ohne fertige Treffer, aber mit mindestens einem Zug. Die Steine fallen zum Start
-- spaltenweise versetzt von oben herein.
local function FillBoard()
    for col = 1, COLS do
        for row = 1, ROWS do
            if grid[col] and grid[col][row] and grid[col][row].view then
                ReleaseGem(grid[col][row])
            end
        end
    end

    for _ = 1, MAX_SHUFFLE_TRIES do
        local colors = {}
        for col = 1, COLS do
            colors[col] = {}
            for row = 1, ROWS do
                local color
                repeat
                    color = math.random(COLOR_COUNT)
                    local horizontal = col > 2 and colors[col - 1][row] == color and colors[col - 2][row] == color
                    local vertical = row > 2 and colors[col][row - 1] == color and colors[col][row - 2] == color
                until not horizontal and not vertical
                colors[col][row] = color
            end
        end

        grid = {}
        for col = 1, COLS do
            grid[col] = {}
            for row = 1, ROWS do
                grid[col][row] = { color = colors[col][row], col = col, row = row }
            end
        end
        if FindPossibleMove() then
            break
        end
    end

    for col = 1, COLS do
        for row = 1, ROWS do
            local data = grid[col][row]
            local delay = (col - 1) * INTRO_COLUMN_DELAY + (ROWS - row) * INTRO_ROW_DELAY
            grid[col][row] = NewGem(data.color, col, row, (row - 1 - ROWS) * CELL, delay)
        end
    end
end

function GemRush.Start(modeId)
    mode = modeId == "time" and "time" or "moves"
    score = 0
    displayedScore = 0
    movesLeft = MOVE_LIMIT
    timeLeft = TIME_LIMIT
    cascade = 0
    bestCascade = 1
    swapPair = nil
    selected = nil
    press = nil
    idleTimer = 0
    shownLimit = nil
    resultSaved = false

    ClearEffects()
    FillBoard()
    hintMove = nil

    state = "running"
    phase = "fall"
    overlay:Hide()
    Sounds.Play("start")
end

function GemRush.Pause()
    if state ~= "running" then
        return
    end
    state = "paused"
    press = nil
    Sounds.Play("pause")
    ShowOverlay("PAUSE", "Die Zeit ist angehalten.", "Weiter", function()
        GemRush.Resume()
    end)
end

function GemRush.Resume()
    if state ~= "paused" then
        return
    end
    state = "running"
    overlay:Hide()
    Sounds.Play("resume")
end

function GemRush.IsPaused()
    return state == "paused"
end

-- Beide Modi haben ein Limit. Abgebrochene Runden zählen daher nicht für die Bestenliste.
function GemRush.Stop(reason)
    if (state == "running" or state == "paused") and reason == "flightEnded" and score > 0 then
        print(PREFIX .. "Gelandet! Die Runde Edelstein-Rausch wurde abgebrochen und zählt nicht für die Bestenliste.")
    end

    state = "idle"
    press = nil
    if overlay then
        overlay:Hide()
    end
end

table.insert(addonTable.FlightGames, {
    id = GAME_ID,
    title = "Edelstein-Rausch",
    description = "Steine tauschen, Dreierreihen bilden.",
    accent = { 0.28, 0.75, 0.7 },
    modes = {
        { id = "moves", title = "30 Züge" },
        { id = "time", title = "2 Minuten" },
    },
    scoreLabel = "PUNKTE",
    secondaryLabel = "KOMBO",
    module = GemRush,
})
