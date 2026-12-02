local addonName, addonTable = ...

-- Tetris: Fallende Vierer-Blöcke stapeln und volle Reihen abräumen.
local Tetris = {}
addonTable.TetrisGame = Tetris

-- Spielfeld
local COLS = 10
local ROWS = 20                 -- sichtbare Reihen
local HIDDEN_ROWS = 2           -- Puffer oberhalb, damit Drehungen am oberen Rand klappen
local TOTAL_ROWS = ROWS + HIDDEN_ROWS
local NEXT_COUNT = 3

-- Ablauf
local LOCK_DELAY = 0.5          -- so lange darf ein aufgesetzter Block noch geschoben werden
local MAX_LOCK_RESETS = 15      -- verhindert endloses Hin- und Herschieben am Boden
local DAS_DELAY = 0.17          -- gedrückt halten: Wartezeit bis zur automatischen Wiederholung
local ARR_INTERVAL = 0.045      -- danach ein Feld pro Intervall
local SOFT_DROP_INTERVAL = 0.035
local CLEAR_SECONDS = 0.22
local LINES_PER_LEVEL = 10
local LINE_POINTS = { 100, 300, 500, 800 }
local MAX_FRAME_SECONDS = 0.1
local GAME_ID = "tetris"
local SPEED_MODE_SECONDS = 120
local TIME_WARNING_SECONDS = 10
local Sounds = addonTable.FlightSounds

-- Layout
local CELL = 22
local BOARD_BORDER = 2
local SIDE_WIDTH = 110
local PADDING = 12
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local EMPTY_COLOR = { 0.07, 0.08, 0.11, 0.92 }
local GHOST_ALPHA = 0.22
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

-- Zellen in einer quadratischen Box (x nach rechts, y nach unten), Grundstellung.
local PIECES = {
    I = { size = 4, color = { 0.0, 0.42, 0.85 }, cells = { { 0, 1 }, { 1, 1 }, { 2, 1 }, { 3, 1 } } },
    J = { size = 3, color = { 0.5, 0.34, 0.85 }, cells = { { 0, 0 }, { 0, 1 }, { 1, 1 }, { 2, 1 } } },
    L = { size = 3, color = { 0.35, 0.78, 0.95 }, cells = { { 2, 0 }, { 0, 1 }, { 1, 1 }, { 2, 1 } } },
    O = { size = 2, color = { 1.0, 0.84, 0.0 }, cells = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } } },
    S = { size = 3, color = { 0.25, 0.72, 0.4 }, cells = { { 1, 0 }, { 2, 0 }, { 0, 1 }, { 1, 1 } } },
    T = { size = 3, color = { 0.88, 0.12, 0.18 }, cells = { { 1, 0 }, { 0, 1 }, { 1, 1 }, { 2, 1 } } },
    Z = { size = 3, color = { 0.97, 0.52, 0.12 }, cells = { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 2, 1 } } },
}
local PIECE_KEYS = { "I", "J", "L", "O", "S", "T", "Z" }

-- Drehungen im Uhrzeigersinn vorberechnen: rotations[1] = Grundstellung, rotations[2] = 90°, ...
for _, piece in pairs(PIECES) do
    piece.rotations = {}
    local cells = piece.cells
    for state = 1, 4 do
        piece.rotations[state] = cells
        local rotated = {}
        for index, cell in ipairs(cells) do
            rotated[index] = { piece.size - 1 - cell[2], cell[1] }
        end
        cells = rotated
    end
end

-- Ausweichversuche beim Drehen (x nach rechts, y nach oben), Schlüssel "von>nach".
local KICKS = {
    ["0>1"] = { { 0, 0 }, { -1, 0 }, { -1, 1 }, { 0, -2 }, { -1, -2 } },
    ["1>0"] = { { 0, 0 }, { 1, 0 }, { 1, -1 }, { 0, 2 }, { 1, 2 } },
    ["1>2"] = { { 0, 0 }, { 1, 0 }, { 1, -1 }, { 0, 2 }, { 1, 2 } },
    ["2>1"] = { { 0, 0 }, { -1, 0 }, { -1, 1 }, { 0, -2 }, { -1, -2 } },
    ["2>3"] = { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, -2 }, { 1, -2 } },
    ["3>2"] = { { 0, 0 }, { -1, 0 }, { -1, -1 }, { 0, 2 }, { -1, 2 } },
    ["3>0"] = { { 0, 0 }, { -1, 0 }, { -1, -1 }, { 0, 2 }, { -1, 2 } },
    ["0>3"] = { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, -2 }, { 1, -2 } },
}
local I_KICKS = {
    ["0>1"] = { { 0, 0 }, { -2, 0 }, { 1, 0 }, { -2, -1 }, { 1, 2 } },
    ["1>0"] = { { 0, 0 }, { 2, 0 }, { -1, 0 }, { 2, 1 }, { -1, -2 } },
    ["1>2"] = { { 0, 0 }, { -1, 0 }, { 2, 0 }, { -1, 2 }, { 2, -1 } },
    ["2>1"] = { { 0, 0 }, { 1, 0 }, { -2, 0 }, { 1, -2 }, { -2, 1 } },
    ["2>3"] = { { 0, 0 }, { 2, 0 }, { -1, 0 }, { 2, 1 }, { -1, -2 } },
    ["3>2"] = { { 0, 0 }, { -2, 0 }, { 1, 0 }, { -2, -1 }, { 1, 2 } },
    ["3>0"] = { { 0, 0 }, { 1, 0 }, { -2, 0 }, { 1, -2 }, { -2, 1 } },
    ["0>3"] = { { 0, 0 }, { -1, 0 }, { 2, 0 }, { -1, 2 }, { 2, -1 } },
}

-- Y/X liegen auf deutschen Tastaturen nebeneinander, daher drehen sowohl Y als auch Z links herum.
local KEY_ACTIONS = {
    LEFT = "left", A = "left",
    RIGHT = "right", D = "right",
    DOWN = "soft", S = "soft",
    UP = "cw", W = "cw", X = "cw", E = "cw",
    Y = "ccw", Z = "ccw", Q = "ccw",
    SPACE = "hard",
    C = "hold", LSHIFT = "hold", RSHIFT = "hold",
    P = "pause", ESCAPE = "pause",
}

-- Darstellung
local root
local overlay
local overlayTitle
local overlayText
local overlayButton
local scoreValue
local recordValue
local levelValue
local linesValue
local timeValue
local cellViews = {}
local nextSlots = {}
local holdSlot

-- Zustand
local state = "idle"            -- idle | running | paused | over
local mode = "normal"           -- normal (endlos) | speed (2 Minuten)
local roundSeconds = 0          -- gespielte Zeit ohne Pausen
local shownSeconds
local board = {}
local bag = {}
local queue = {}
local current                   -- { key, rot (0-3), x, y }: linke obere Ecke der Box auf dem Feld
local holdKey
local holdUsed = false
local score = 0
local lines = 0
local level = 1
local gravityTimer = 0
local lockTimer = 0
local lockResets = 0
local lowestY = 0
local clearingRows
local clearTimer = 0
local heldKeys = {}
local dasDir = 0
local dasTimer = 0
local arrTimer = 0
local resultSaved = false
local keyboardEnabled = false
local boardDirty = true
local statsDirty = true

local GameOver
local TimeUp

-- ---------------------------------------------------------------------------
-- Rekorde
-- ---------------------------------------------------------------------------

local function GetHighscore()
    return addonTable.Leaderboard.GetPersonalBest(GAME_ID, mode)
end

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

-- Gibt zurück, ob ein neuer Rekord aufgestellt wurde. Jede Runde zählt nur einmal.
local function SaveResult()
    if resultSaved then
        return false
    end
    resultSaved = true
    return addonTable.Leaderboard.SubmitScore(GAME_ID, mode, score, lines)
end

local function FormatTime(seconds)
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

-- ---------------------------------------------------------------------------
-- Spiellogik
-- ---------------------------------------------------------------------------

local function GetGravityInterval()
    return math.max(0.03, (0.8 - (level - 1) * 0.007) ^ (level - 1))
end

local function ResetBoard()
    board = {}
    for row = 1, TOTAL_ROWS do
        board[row] = {}
    end
end

local function RefillBag()
    bag = {}
    for index, key in ipairs(PIECE_KEYS) do
        bag[index] = key
    end
    for index = #bag, 2, -1 do
        local other = math.random(index)
        bag[index], bag[other] = bag[other], bag[index]
    end
end

local function FillQueue()
    while #queue < NEXT_COUNT do
        if #bag == 0 then
            RefillBag()
        end
        table.insert(queue, table.remove(bag))
    end
end

local function Fits(key, rot, x, y)
    for _, cell in ipairs(PIECES[key].rotations[rot + 1]) do
        local col, row = x + cell[1], y + cell[2]
        if col < 1 or col > COLS or row < 1 or row > TOTAL_ROWS or board[row][col] then
            return false
        end
    end
    return true
end

local function IsGrounded()
    return not Fits(current.key, current.rot, current.x, current.y + 1)
end

local function GetGhostY()
    local y = current.y
    while Fits(current.key, current.rot, current.x, y + 1) do
        y = y + 1
    end
    return y
end

-- Jede erfolgreiche Bewegung gibt dem Spieler am Boden wieder etwas Zeit, aber nicht unbegrenzt.
local function OnPieceMoved()
    boardDirty = true
    if current.y > lowestY then
        lowestY = current.y
        lockResets = 0
    end
    if lockResets < MAX_LOCK_RESETS then
        lockTimer = 0
        if IsGrounded() then
            lockResets = lockResets + 1
        end
    end
end

local function TryMove(dx, dy)
    if not current or not Fits(current.key, current.rot, current.x + dx, current.y + dy) then
        return false
    end
    current.x = current.x + dx
    current.y = current.y + dy
    OnPieceMoved()
    return true
end

local function TryRotate(direction)
    if not current or current.key == "O" then
        return false
    end

    local from = current.rot
    local to = (from + direction) % 4
    local kicks = (current.key == "I" and I_KICKS or KICKS)[from .. ">" .. to]
    for _, kick in ipairs(kicks) do
        local x, y = current.x + kick[1], current.y - kick[2]
        if Fits(current.key, to, x, y) then
            current.rot, current.x, current.y = to, x, y
            OnPieceMoved()
            return true
        end
    end
    return false
end

local function SpawnPiece(key)
    local x = PIECES[key].size == 2 and 5 or 4
    local y = HIDDEN_ROWS + 1
    if not Fits(key, 0, x, y) then
        y = y - 1
        if not Fits(key, 0, x, y) then
            current = nil
            GameOver()
            return
        end
    end

    current = { key = key, rot = 0, x = x, y = y }
    gravityTimer, lockTimer, lockResets = 0, 0, 0
    lowestY = y
    boardDirty = true
    statsDirty = true
end

local function SpawnNext()
    FillQueue()
    local key = table.remove(queue, 1)
    FillQueue()
    holdUsed = false
    SpawnPiece(key)
end

local function HoldPiece()
    if not current or holdUsed then
        return
    end

    local key = current.key
    if holdKey then
        local swapKey = holdKey
        holdKey = key
        SpawnPiece(swapKey)
    else
        holdKey = key
        SpawnNext()
    end
    Sounds.Play("hold")
    holdUsed = true
    statsDirty = true
end

local function FinishClear()
    local cleared = 0
    local newBoard = {}
    local target = TOTAL_ROWS
    for row = TOTAL_ROWS, 1, -1 do
        if clearingRows[row] then
            cleared = cleared + 1
        else
            newBoard[target] = board[row]
            target = target - 1
        end
    end
    for row = target, 1, -1 do
        newBoard[row] = {}
    end
    board = newBoard
    clearingRows = nil

    score = score + LINE_POINTS[math.min(cleared, 4)] * level
    lines = lines + cleared
    local previousLevel = level
    level = 1 + math.floor(lines / LINES_PER_LEVEL)
    statsDirty = true
    boardDirty = true

    if level > previousLevel then
        Sounds.Play("levelUp")
    elseif cleared >= 4 then
        Sounds.Play("tetris")
    elseif cleared >= 2 then
        Sounds.Play("multiClear")
    else
        Sounds.Play("hit")
    end

    SpawnNext()
end

local function LockPiece()
    local allHidden = true
    for _, cell in ipairs(PIECES[current.key].rotations[current.rot + 1]) do
        local row = current.y + cell[2]
        board[row][current.x + cell[1]] = current.key
        if row > HIDDEN_ROWS then
            allHidden = false
        end
    end
    current = nil
    boardDirty = true

    if allHidden then
        GameOver()
        return
    end

    local fullRows
    for row = 1, TOTAL_ROWS do
        local complete = true
        for col = 1, COLS do
            if not board[row][col] then
                complete = false
                break
            end
        end
        if complete then
            fullRows = fullRows or {}
            fullRows[row] = true
        end
    end

    if fullRows then
        clearingRows = fullRows
        clearTimer = CLEAR_SECONDS
    else
        SpawnNext()
    end
end

local function HardDrop()
    if not current then
        return
    end
    local dropped = GetGhostY() - current.y
    current.y = current.y + dropped
    score = score + dropped * 2
    statsDirty = true
    Sounds.Play("hardDrop")
    LockPiece()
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
    dasDir, dasTimer, arrTimer = 0, 0, 0
end

local function UpdateGame(elapsed)
    roundSeconds = roundSeconds + elapsed
    if mode == "speed" and roundSeconds >= SPEED_MODE_SECONDS then
        roundSeconds = SPEED_MODE_SECONDS
        TimeUp()
        return
    end

    if clearingRows then
        clearTimer = clearTimer - elapsed
        boardDirty = true
        if clearTimer <= 0 then
            FinishClear()
        end
        return
    end
    if not current then
        return
    end

    if dasDir ~= 0 then
        dasTimer = dasTimer + elapsed
        if dasTimer >= DAS_DELAY then
            arrTimer = arrTimer + elapsed
            while arrTimer >= ARR_INTERVAL do
                arrTimer = arrTimer - ARR_INTERVAL
                if not TryMove(dasDir, 0) then
                    arrTimer = 0
                    break
                end
            end
        end
    end

    if IsGrounded() then
        gravityTimer = 0
        lockTimer = lockTimer + elapsed
        if lockTimer >= LOCK_DELAY then
            LockPiece()
        end
        return
    end

    local softDrop = HasHeld("soft")
    local interval = GetGravityInterval()
    if softDrop then
        interval = math.min(interval, SOFT_DROP_INTERVAL)
    end

    gravityTimer = gravityTimer + elapsed
    while gravityTimer >= interval do
        gravityTimer = gravityTimer - interval
        if not TryMove(0, 1) then
            gravityTimer = 0
            break
        end
        if softDrop then
            score = score + 1
            statsDirty = true
        end
    end
end

-- ---------------------------------------------------------------------------
-- Darstellung
-- ---------------------------------------------------------------------------

local function CreateText(parent, size)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, "")
    text:SetTextColor(1, 1, 1)
    text:SetJustifyH("LEFT")
    return text
end

local function SetCellEmpty(view)
    view.base:SetColorTexture(EMPTY_COLOR[1], EMPTY_COLOR[2], EMPTY_COLOR[3], EMPTY_COLOR[4])
    view.shine:Hide()
end

local function SetCellBlock(view, key, alpha)
    local color = PIECES[key].color
    view.base:SetColorTexture(color[1], color[2], color[3], alpha)
    view.shine:SetShown(alpha >= 1)
end

local function RenderBoard()
    boardDirty = false

    local marks = {}
    if current then
        local rotation = PIECES[current.key].rotations[current.rot + 1]
        local ghostY = GetGhostY()
        for _, cell in ipairs(rotation) do
            marks[(ghostY + cell[2]) * 100 + current.x + cell[1]] = "ghost"
        end
        for _, cell in ipairs(rotation) do
            marks[(current.y + cell[2]) * 100 + current.x + cell[1]] = "piece"
        end
    end

    local flash = clearingRows and math.max(0, clearTimer / CLEAR_SECONDS) or 0
    for visibleRow = 1, ROWS do
        local row = visibleRow + HIDDEN_ROWS
        local rowViews = cellViews[visibleRow]
        for col = 1, COLS do
            local view = rowViews[col]
            local mark = marks[row * 100 + col]
            if clearingRows and clearingRows[row] then
                view.base:SetColorTexture(1, 1, 1, 0.25 + 0.75 * flash)
                view.shine:Hide()
            elseif mark == "piece" then
                SetCellBlock(view, current.key, 1)
            elseif board[row][col] then
                SetCellBlock(view, board[row][col], 1)
            elseif mark == "ghost" then
                SetCellBlock(view, current.key, GHOST_ALPHA)
            else
                SetCellEmpty(view)
            end
        end
    end
end

local function CreatePreview(parent, size)
    local slot = CreateFrame("Frame", nil, parent)
    slot:SetSize(size * 4, size * 2)
    slot.size = size
    slot.blocks = {}
    for index = 1, 4 do
        local block = slot:CreateTexture(nil, "ARTWORK")
        block:SetSize(size - 1, size - 1)
        slot.blocks[index] = block
    end
    return slot
end

local function ShowPreview(slot, key, dimmed)
    if not key then
        for _, block in ipairs(slot.blocks) do
            block:Hide()
        end
        return
    end

    local piece = PIECES[key]
    local cells = piece.rotations[1]
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for _, cell in ipairs(cells) do
        minX, maxX = math.min(minX, cell[1]), math.max(maxX, cell[1])
        minY, maxY = math.min(minY, cell[2]), math.max(maxY, cell[2])
    end

    local size = slot.size
    local offsetX = (4 - (maxX - minX + 1)) * size / 2
    local offsetY = (2 - (maxY - minY + 1)) * size / 2
    local color = piece.color
    for index, cell in ipairs(cells) do
        local block = slot.blocks[index]
        block:ClearAllPoints()
        block:SetPoint("TOPLEFT", slot, "TOPLEFT", offsetX + (cell[1] - minX) * size, -(offsetY + (cell[2] - minY) * size))
        block:SetColorTexture(color[1], color[2], color[3], dimmed and 0.35 or 1)
        block:Show()
    end
end

local function RenderStats()
    statsDirty = false
    scoreValue:SetText(FormatNumber(score))
    recordValue:SetText(FormatNumber(math.max(GetHighscore(), score)))
    levelValue:SetText(tostring(level))
    linesValue:SetText(tostring(lines))
    for index, slot in ipairs(nextSlots) do
        ShowPreview(slot, queue[index])
    end
    ShowPreview(holdSlot, holdKey, holdUsed)
end

-- Normal zählt die Zeit hoch, Speed zählt die verbleibende Zeit herunter.
local function UpdateTimeText()
    local seconds
    if mode == "speed" then
        seconds = math.max(0, math.ceil(SPEED_MODE_SECONDS - roundSeconds))
    else
        seconds = math.floor(roundSeconds)
    end
    if seconds == shownSeconds then
        return
    end
    shownSeconds = seconds

    timeValue:SetText(FormatTime(seconds))
    if mode == "speed" and seconds <= TIME_WARNING_SECONDS then
        timeValue:SetTextColor(1, 0.3, 0.3)
        if seconds > 0 and state == "running" then
            Sounds.Play("countdown")
        end
    else
        timeValue:SetTextColor(1, 1, 1)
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
-- Tastatur
-- ---------------------------------------------------------------------------

local function WantsKeyboard()
    return state == "running" or state == "paused"
end

-- Ein Frame mit Tastatur schluckt sonst alle Tasten. Propagation ist im Kampf gesperrt, daher
-- wird die Tastatur nur außerhalb des Kampfes umgeschaltet (Nachholen im OnUpdate).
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

local function HandleAction(action, key)
    if action == "pause" then
        if state == "running" then
            Tetris.Pause()
        else
            Tetris.Resume()
        end
        return
    end

    if action == "left" or action == "right" or action == "soft" then
        heldKeys[key] = action
    end

    if action == "left" or action == "right" then
        dasDir = action == "left" and -1 or 1
        dasTimer, arrTimer = 0, 0
        TryMove(dasDir, 0)
    elseif action == "soft" then
        if TryMove(0, 1) then
            score = score + 1
            statsDirty = true
            gravityTimer = 0
        end
    elseif action == "cw" or action == "ccw" then
        if TryRotate(action == "cw" and 1 or -1) then
            Sounds.Play("rotate")
        end
    elseif action == "hard" then
        HardDrop()
    elseif action == "hold" then
        HoldPiece()
    end
end

local function OnKeyDown(key)
    local action = KEY_ACTIONS[key]
    local handled = false
    if action and not IsControlKeyDown() and not IsAltKeyDown() then
        if state == "running" then
            handled = true
        elseif state == "paused" then
            -- Im Pausenmenü öffnet Escape wieder ganz normal das Spielmenü.
            handled = key == "P"
        end
    end

    SetPropagation(not handled)
    if handled then
        HandleAction(action, key)
    end
end

local function OnKeyUp(key)
    local action = heldKeys[key]
    heldKeys[key] = nil
    if action == "left" and dasDir == -1 and not HasHeld("left") then
        dasDir = HasHeld("right") and 1 or 0
        dasTimer, arrTimer = 0, 0
    elseif action == "right" and dasDir == 1 and not HasHeld("right") then
        dasDir = HasHeld("left") and -1 or 0
        dasTimer, arrTimer = 0, 0
    end
    SetPropagation(true)
end

-- ---------------------------------------------------------------------------
-- Aufbau
-- ---------------------------------------------------------------------------

local function CreateBoard()
    local boardFrame = CreateFrame("Frame", nil, root, "BackdropTemplate")
    boardFrame:SetSize(COLS * CELL + BOARD_BORDER * 2, ROWS * CELL + BOARD_BORDER * 2)
    boardFrame:SetPoint("TOPLEFT", root, "TOPLEFT", PADDING, -10)
    boardFrame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = BOARD_BORDER })
    boardFrame:SetBackdropColor(0.02, 0.02, 0.03, 0.95)
    boardFrame:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)

    for visibleRow = 1, ROWS do
        cellViews[visibleRow] = {}
        for col = 1, COLS do
            local left = BOARD_BORDER + (col - 1) * CELL
            local top = BOARD_BORDER + (visibleRow - 1) * CELL

            local base = boardFrame:CreateTexture(nil, "ARTWORK", nil, 1)
            base:SetSize(CELL - 1, CELL - 1)
            base:SetPoint("TOPLEFT", boardFrame, "TOPLEFT", left, -top)

            local shine = boardFrame:CreateTexture(nil, "ARTWORK", nil, 2)
            shine:SetSize(CELL - 1, 4)
            shine:SetPoint("TOPLEFT", base, "TOPLEFT", 0, 0)
            shine:SetColorTexture(1, 1, 1, 0.25)

            local view = { base = base, shine = shine }
            SetCellEmpty(view)
            cellViews[visibleRow][col] = view
        end
    end

    overlay = CreateFrame("Frame", nil, boardFrame)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(boardFrame:GetFrameLevel() + 10)
    local overlayBackground = overlay:CreateTexture(nil, "BACKGROUND")
    overlayBackground:SetAllPoints()
    overlayBackground:SetColorTexture(0, 0, 0, 0.72)

    overlayTitle = CreateText(overlay, 24)
    overlayTitle:SetPoint("CENTER", overlay, "CENTER", 0, 50)
    overlayTitle:SetJustifyH("CENTER")
    overlayTitle:SetTextColor(1, 0.84, 0.0)

    overlayText = CreateText(overlay, 12)
    overlayText:SetPoint("TOP", overlayTitle, "BOTTOM", 0, -12)
    overlayText:SetWidth(COLS * CELL - 20)
    overlayText:SetJustifyH("CENTER")

    overlayButton = CreateFrame("Button", nil, overlay, "UIPanelButtonTemplate")
    overlayButton:SetSize(120, 24)
    overlayButton:SetPoint("TOP", overlayText, "BOTTOM", 0, -16)
    overlay:Hide()

    return boardFrame
end

local function CreateSidePanel(boardFrame)
    local side = CreateFrame("Frame", nil, root)
    side:SetSize(SIDE_WIDTH, ROWS * CELL)
    side:SetPoint("TOPLEFT", boardFrame, "TOPRIGHT", PADDING, 0)

    local function Label(text, x, y)
        local label = CreateText(side, 10)
        label:SetPoint("TOPLEFT", side, "TOPLEFT", x, y)
        label:SetTextColor(0.55, 0.62, 0.75)
        label:SetText(text)
        return label
    end

    local function Value(size, x, y)
        local value = CreateText(side, size)
        value:SetPoint("TOPLEFT", side, "TOPLEFT", x, y)
        return value
    end

    Label("PUNKTE", 0, 0)
    scoreValue = Value(18, 0, -14)

    Label("REKORD", 0, -40)
    recordValue = Value(13, 0, -54)
    recordValue:SetTextColor(1, 0.82, 0.2)

    Label("LEVEL", 0, -76)
    levelValue = Value(16, 0, -90)
    Label("REIHEN", 56, -76)
    linesValue = Value(16, 56, -90)

    Label("ZEIT", 0, -114)
    timeValue = Value(16, 0, -128)

    local newGameButton = CreateFrame("Button", nil, side, "UIPanelButtonTemplate")
    newGameButton:SetSize(54, 20)
    newGameButton:SetPoint("TOPLEFT", side, "TOPLEFT", 56, -120)
    newGameButton:SetText("Neu")
    newGameButton:SetScript("OnClick", function()
        Tetris.Restart()
    end)

    Label("NÄCHSTE", 0, -154)
    local slotY = -170
    for index = 1, NEXT_COUNT do
        local slot = CreatePreview(side, index == 1 and 18 or 13)
        slot:SetPoint("TOPLEFT", side, "TOPLEFT", 0, slotY)
        slotY = slotY - slot:GetHeight() - 8
        nextSlots[index] = slot
    end

    Label("HALTEN", 0, slotY - 6)
    holdSlot = CreatePreview(side, 16)
    holdSlot:SetPoint("TOPLEFT", side, "TOPLEFT", 0, slotY - 22)

    local hint = CreateText(side, 10)
    hint:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 0, 0)
    hint:SetWidth(SIDE_WIDTH)
    hint:SetSpacing(2)
    hint:SetTextColor(0.6, 0.64, 0.72)
    hint:SetText(
        "|cffffffffPfeile / A D|r bewegen\n" ..
        "|cffffffffHoch / W|r drehen\n" ..
        "|cffffffffY / Q|r links drehen\n" ..
        "|cffffffffRunter / S|r schneller\n" ..
        "|cffffffffLeertaste|r fallen\n" ..
        "|cffffffffC / Shift|r halten\n" ..
        "|cffffffffP|r Pause")
end

function Tetris.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    local boardFrame = CreateBoard()
    CreateSidePanel(boardFrame)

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
            UpdateGame(math.min(elapsed, MAX_FRAME_SECONDS))
        end
        UpdateTimeText()
        if boardDirty then
            RenderBoard()
        end
        if statsDirty then
            RenderStats()
        end
    end)

    ResetBoard()
    return root
end

-- ---------------------------------------------------------------------------
-- Schnittstelle für das Flugspiele-Menü
-- ---------------------------------------------------------------------------

local function FinishRound(title, endSound)
    state = "over"
    current = nil
    clearingRows = nil
    boardDirty = true
    statsDirty = true
    ClearHeldKeys()

    local isRecord = SaveResult()
    Sounds.Play(isRecord and "record" or endSound)
    local text = "Punkte: " .. FormatNumber(score) .. "\nReihen: " .. lines
    if isRecord then
        text = text .. "\n\n|cffffd100Neuer Rekord!|r"
    end
    ShowOverlay(title, text, "Nochmal", function()
        Tetris.Start(mode)
    end)
    RefreshKeyboard()
end

GameOver = function()
    FinishRound("GAME OVER", "gameOver")
end

TimeUp = function()
    FinishRound("ZEIT UM!", "timeUp")
end

function Tetris.Start(modeId)
    mode = modeId == "speed" and "speed" or "normal"
    roundSeconds = 0
    shownSeconds = nil
    ResetBoard()
    bag = {}
    queue = {}
    holdKey = nil
    holdUsed = false
    score, lines, level = 0, 0, 1
    clearingRows = nil
    resultSaved = false
    ClearHeldKeys()

    state = "running"
    overlay:Hide()
    Sounds.Play("start")
    SpawnNext()
    boardDirty = true
    statsDirty = true
    RefreshKeyboard()
end

function Tetris.Pause()
    if state ~= "running" then
        return
    end
    state = "paused"
    ClearHeldKeys()
    Sounds.Play("pause")
    ShowOverlay("PAUSE", "Drücke P oder klicke auf Weiter.", "Weiter", function()
        Tetris.Resume()
    end)
end

function Tetris.Resume()
    if state ~= "paused" then
        return
    end
    state = "running"
    overlay:Hide()
    Sounds.Play("resume")
end

-- Bricht die laufende Runde ab und startet sofort neu. Stop sichert dabei den Normal-Punktestand.
function Tetris.Restart()
    Tetris.Stop("restart")
    Tetris.Start(mode)
end

function Tetris.IsPaused()
    return state == "paused"
end

function Tetris.Stop(reason)
    local wasPlaying = state == "running" or state == "paused"
    if wasPlaying and mode == "speed" then
        -- Speed-Runden zählen nur vollständig gespielt, sonst wären sie nicht vergleichbar.
        if reason == "flightEnded" and score > 0 then
            print(PREFIX .. "Gelandet! Die Speed-Runde wurde abgebrochen und zählt nicht für die Bestenliste.")
        end
    elseif wasPlaying then
        local isRecord = SaveResult()
        if reason == "flightEnded" and score > 0 then
            print(PREFIX .. "Gelandet! Tetris beendet mit " .. FormatNumber(score) .. " Punkten (" .. lines ..
                " Reihen)" .. (isRecord and " - neuer Rekord!" or "."))
        end
    end

    state = "idle"
    current = nil
    clearingRows = nil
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
    title = "Tetris",
    description = "Blöcke stapeln, Reihen abräumen.",
    accent = { 0.55, 0.42, 0.9 },
    modes = {
        { id = "normal", title = "Normal" },
        { id = "speed", title = "Speed (2 Min)" },
    },
    scoreLabel = "PUNKTE",
    secondaryLabel = "REIHEN",
    module = Tetris,
})
