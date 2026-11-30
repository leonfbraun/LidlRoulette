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
local MOVE_SPEED = 620          -- Pixel pro Sekunde beim Tauschen und Fallen
local CLEAR_SECONDS = 0.2
local DRAG_DISTANCE = 16
local HINT_DELAY = 6
local MESSAGE_SECONDS = 1.2
local POINTS_PER_GEM = 10
local MAX_SHUFFLE_TRIES = 100

-- Darstellung
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local MATCH_SOUND = "Interface\\AddOns\\LidlRoulette\\src\\Media\\Sounds\\OSU\\OsuHitSound.ogg"
local SPECIAL_SOUND = 888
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
local board
local scoreText
local limitText
local recordText
local messageText
local selectionFrame
local hintFrame
local overlay
local overlayTitle
local overlayText
local overlayButton
local viewPool = {}

-- Zustand
local state = "idle"            -- idle | running | paused | over
local phase = "input"           -- input | swap | swapback | clear | fall
local mode = "moves"
local grid = {}
local score = 0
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
    messageText:SetAlpha(1)
    messageTimer = MESSAGE_SECONDS
end

-- ---------------------------------------------------------------------------
-- Steine
-- ---------------------------------------------------------------------------

local function CreateGemView()
    local view = CreateFrame("Frame", nil, board)
    view:SetSize(CELL, CELL)
    view.rows = {}
    for row = 1, 9 do
        view.rows[row] = view:CreateTexture(nil, "ARTWORK", nil, 1)
    end

    view.shine = view:CreateTexture(nil, "ARTWORK", nil, 3)
    view.shine:SetSize(PIXEL, PIXEL)
    view.shine:SetColorTexture(1, 1, 1, 0.75)

    view.stripeH = view:CreateTexture(nil, "ARTWORK", nil, 4)
    view.stripeH:SetSize(CELL - 6, 4)
    view.stripeH:SetPoint("CENTER")
    view.stripeH:SetColorTexture(1, 1, 1, 0.9)

    view.stripeV = view:CreateTexture(nil, "ARTWORK", nil, 4)
    view.stripeV:SetSize(4, CELL - 6)
    view.stripeV:SetPoint("CENTER")
    view.stripeV:SetColorTexture(1, 1, 1, 0.9)

    view.bombRing = view:CreateTexture(nil, "ARTWORK", nil, 4)
    view.bombRing:SetSize(16, 16)
    view.bombRing:SetPoint("CENTER")
    view.bombRing:SetColorTexture(1, 1, 1, 0.95)

    view.bombCore = view:CreateTexture(nil, "ARTWORK", nil, 5)
    view.bombCore:SetSize(10, 10)
    view.bombCore:SetPoint("CENTER")
    view.bombCore:SetColorTexture(0.08, 0.08, 0.1, 1)

    return view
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
            texture:SetPoint("TOPLEFT", view, "TOPLEFT",
                GEM_OFFSET + (run.start - 1) * PIXEL, -(GEM_OFFSET + (row - 1) * PIXEL))
            if isPrism then
                local color = GEM_COLORS[(row - 1) % COLOR_COUNT + 1]
                texture:SetColorTexture(color[1], color[2], color[3], 1)
            else
                local shade = 1.15 - row * 0.05
                texture:SetColorTexture(math.min(1, base[1] * shade), math.min(1, base[2] * shade),
                    math.min(1, base[3] * shade), 1)
            end
            texture:Show()
        else
            texture:Hide()
        end
    end

    -- Glanzpunkt oben links in der Form
    local shineRow = runs[2] and 2 or 3
    view.shine:SetPoint("TOPLEFT", view, "TOPLEFT",
        GEM_OFFSET + runs[shineRow].start * PIXEL, -(GEM_OFFSET + shineRow * PIXEL))

    view.stripeH:SetShown(gem.special == "hline")
    view.stripeV:SetShown(gem.special == "vline")
    view.bombRing:SetShown(gem.special == "bomb")
    view.bombCore:SetShown(gem.special == "bomb")
end

local function NewGem(color, col, row, startY)
    local view = table.remove(viewPool) or CreateGemView()
    view:SetAlpha(1)
    view:Show()
    local gem = {
        color = color,
        col = col,
        row = row,
        x = (col - 1) * CELL,
        y = startY or (row - 1) * CELL,
        view = view,
    }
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
                    if a.special == "prism" or b.special == "prism" then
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
local function ClearCells(toClear, protected)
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
    for key in pairs(toClear) do
        local col, row = FromKey(key)
        local gem = grid[col][row]
        if gem and not gem.removing then
            gem.removing = true
            cleared = cleared + 1
        end
    end

    score = score + cleared * POINTS_PER_GEM * math.max(1, cascade)
    if triggeredSpecial then
        PlaySound(SPECIAL_SOUND)
    else
        PlaySoundFile(MATCH_SOUND, "SFX")
    end
    if cascade >= 2 then
        ShowMessage("Kombo x" .. cascade .. "!")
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

    for _, creation in ipairs(creations) do
        local col, row = FromKey(creation.key)
        local gem = grid[col][row]
        gem.special = creation.special
        gem.color = creation.color
        gem.triggered = nil
        ApplyGemLook(gem)
    end
end

-- Prisma getauscht: räumt alle Steine der Farbe des anderen Steins ab (zwei Prismen: alles).
local function ResolvePrismSwap(a, b)
    local prism, other = a, b
    if a.special ~= "prism" then
        prism, other = b, a
    end

    local toClear = { [Key(prism.col, prism.row)] = true }
    prism.triggered = true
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
    ClearCells(toClear, {})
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
            ApplyGemLook(grid[col][row])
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
    end
    idleTimer = 0
    phase = "input"
end

local function SwapGems(a, b)
    grid[a.col][a.row], grid[b.col][b.row] = b, a
    a.col, b.col = b.col, a.col
    a.row, b.row = b.row, a.row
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

-- Bewegt alle Steine Richtung Zielposition. Gibt zurück, ob alles still steht.
local function MoveGems(elapsed)
    local settled = true
    local step = MOVE_SPEED * elapsed
    for col = 1, COLS do
        for row = 1, ROWS do
            local gem = grid[col][row]
            if gem then
                local targetX, targetY = (gem.col - 1) * CELL, (gem.row - 1) * CELL
                local dx, dy = targetX - gem.x, targetY - gem.y
                if dx ~= 0 or dy ~= 0 then
                    gem.x = gem.x + math.max(-step, math.min(step, dx))
                    gem.y = gem.y + math.max(-step, math.min(step, dy))
                    if gem.x ~= targetX or gem.y ~= targetY then
                        settled = false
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

local function CreateText(parent, size, flags)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, flags or "")
    text:SetTextColor(1, 1, 1)
    return text
end

local function PlaceMarker(frame, col, row)
    frame:SetPoint("TOPLEFT", board, "TOPLEFT", (col - 1) * CELL, -(row - 1) * CELL)
end

local function Render(elapsed)
    for col = 1, COLS do
        for row = 1, ROWS do
            local gem = grid[col][row]
            if gem then
                gem.view:SetPoint("TOPLEFT", board, "TOPLEFT", gem.x, -gem.y)
                if gem.removing then
                    gem.view:SetAlpha(math.max(0, clearTimer / CLEAR_SECONDS))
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

    if hintMove and phase == "input" and idleTimer >= HINT_DELAY then
        PlaceMarker(hintFrame, hintMove[1], hintMove[2])
        hintFrame:SetAlpha(0.5 + 0.5 * math.sin(GetTime() * 6))
        hintFrame:Show()
    else
        hintFrame:Hide()
    end

    if messageTimer > 0 then
        messageTimer = messageTimer - elapsed
        messageText:SetAlpha(math.min(1, messageTimer / 0.4))
    end

    scoreText:SetText(FormatNumber(score))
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
    local border = CreateFrame("Frame", nil, root, "BackdropTemplate")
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

    board:SetScript("OnMouseDown", function(_, button)
        OnBoardMouseDown(button)
    end)
    board:SetScript("OnMouseUp", function(_, button)
        OnBoardMouseUp(button)
    end)

    messageText = CreateText(border, 20, "OUTLINE")
    messageText:SetPoint("TOP", board, "BOTTOM", 0, -16)
    messageText:SetTextColor(1, 0.84, 0.0)
    messageText:SetAlpha(0)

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
        if state ~= "running" then
            return
        end
        elapsed = math.min(elapsed, 0.1)
        if press then
            UpdatePress()
        end
        UpdateGame(elapsed)
        if state == "running" then
            Render(elapsed)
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

    local isRecord = SaveResult()
    local text = "Punkte: " .. FormatNumber(score) .. "\nBeste Kombo: x" .. math.max(1, bestCascade)
    if isRecord then
        text = text .. "\n\n|cffffd100Neuer Rekord!|r"
    end
    ShowOverlay(title, text, "Nochmal", function()
        GemRush.Start(mode)
    end)
end

local function FillBoard()
    for col = 1, COLS do
        for row = 1, ROWS do
            if grid[col] and grid[col][row] then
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
                -- Zum Start fallen alle Steine von oben herein.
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
            grid[col][row] = NewGem(data.color, col, row, (row - 1 - ROWS) * CELL)
        end
    end
end

function GemRush.Start(modeId)
    mode = modeId == "time" and "time" or "moves"
    score = 0
    movesLeft = MOVE_LIMIT
    timeLeft = TIME_LIMIT
    cascade = 0
    bestCascade = 1
    swapPair = nil
    selected = nil
    press = nil
    idleTimer = 0
    messageTimer = 0
    messageText:SetAlpha(0)
    shownLimit = nil
    resultSaved = false

    FillBoard()
    hintMove = nil

    state = "running"
    phase = "fall"
    overlay:Hide()
end

function GemRush.Pause()
    if state ~= "running" then
        return
    end
    state = "paused"
    press = nil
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
    description = "Tausche Steine, bilde Dreierreihen, lös Kombos aus.",
    modes = {
        { id = "moves", title = "30 Züge" },
        { id = "time", title = "2 Minuten" },
    },
    scoreLabel = "PUNKTE",
    secondaryLabel = "KOMBO",
    module = GemRush,
})
