local addonName, addonTable = ...

-- Snake: Äpfel fressen, länger und schneller werden, nicht in sich selbst (oder die Wand) fahren.
-- Modi: "classic" (Wände sind tödlich) und "wrap" (am Rand geht es auf der anderen Seite weiter).
local Snake = {}
addonTable.SnakeGame = Snake

local GAME_ID = "snake"

-- Spielfeld
local COLS = 20
local ROWS = 25
local CELL = 17
local BORDER = 2
local HUD_HEIGHT = 22
local START_LENGTH = 3

-- Ablauf
local START_STEP_SECONDS = 0.14
local MIN_STEP_SECONDS = 0.06
local STEP_SPEEDUP = 0.0025     -- pro gefressenem Apfel
local MAX_QUEUED_TURNS = 2      -- schnelle Doppel-Eingaben (z. B. oben, links) gehen nicht verloren
local APPLE_POINTS = 10
local COIN_POINTS = 50
local COIN_EVERY_APPLES = 5
local COIN_SECONDS = 6
local COIN_BLINK_SECONDS = 2

-- Darstellung
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local EMPTY_COLORS = { { 0.07, 0.09, 0.08, 0.95 }, { 0.085, 0.105, 0.095, 0.95 } }
local HEAD_COLOR = { 0.55, 1.0, 0.45 }
local BODY_START_COLOR = { 0.3, 0.85, 0.35 }
local BODY_END_COLOR = { 0.12, 0.42, 0.2 }
local APPLE_COLOR = { 0.92, 0.18, 0.2 }
local COIN_COLOR = { 1.0, 0.82, 0.15 }
local DEAD_COLOR = { 1.0, 0.25, 0.25 }
local Sounds = addonTable.FlightSounds
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

local DIRECTIONS = {
    up = { 0, -1 },
    down = { 0, 1 },
    left = { -1, 0 },
    right = { 1, 0 },
}
local OPPOSITE = { up = "down", down = "up", left = "right", right = "left" }

local KEY_ACTIONS = {
    UP = "up", W = "up",
    DOWN = "down", S = "down",
    LEFT = "left", A = "left",
    RIGHT = "right", D = "right",
    P = "pause", ESCAPE = "pause",
}

-- Darstellung
local root
local board
local cellViews = {}
local eyes = {}
local scoreText
local lengthText
local recordText
local hintText
local overlay
local overlayTitle
local overlayText
local overlayButton

-- Zustand
local state = "idle"            -- idle | running | paused | over
local mode = "classic"
local body = {}                 -- Zellindizes, body[1] = Schwanz, body[#body] = Kopf
local occupied = {}
local direction = "right"
local turnQueue = {}
local waitingForInput = true
local stepTimer = 0
local stepSeconds = START_STEP_SECONDS
local apple
local coin
local coinTimer = 0
local applesEaten = 0
local score = 0
local dead = false
local dirty = true
local heldKeys = {}
local keyboardEnabled = false
local resultSaved = false

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function ToIndex(col, row)
    return (row - 1) * COLS + col
end

local function ToCell(index)
    return (index - 1) % COLS + 1, math.floor((index - 1) / COLS) + 1
end

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

local function GetHighscore()
    return addonTable.Leaderboard.GetPersonalBest(GAME_ID, mode)
end

local function SaveResult()
    if resultSaved then
        return false
    end
    resultSaved = true
    return addonTable.Leaderboard.SubmitScore(GAME_ID, mode, score, #body)
end

local function RandomFreeCell()
    local free = {}
    for index = 1, COLS * ROWS do
        if not occupied[index] and index ~= apple and index ~= coin then
            table.insert(free, index)
        end
    end
    if #free == 0 then
        return nil
    end
    return free[math.random(#free)]
end

-- ---------------------------------------------------------------------------
-- Spiellogik
-- ---------------------------------------------------------------------------

local FinishRound

local function QueueTurn(newDirection)
    local last = turnQueue[#turnQueue] or direction
    if newDirection == last or newDirection == OPPOSITE[last] or #turnQueue >= MAX_QUEUED_TURNS then
        return
    end
    table.insert(turnQueue, newDirection)
end

local function Step()
    if #turnQueue > 0 then
        direction = table.remove(turnQueue, 1)
    end

    local headCol, headRow = ToCell(body[#body])
    local delta = DIRECTIONS[direction]
    local col, row = headCol + delta[1], headRow + delta[2]

    if col < 1 or col > COLS or row < 1 or row > ROWS then
        if mode == "classic" then
            dead = true
            FinishRound("CRASH!")
            return
        end
        col = (col - 1) % COLS + 1
        row = (row - 1) % ROWS + 1
    end

    local newHead = ToIndex(col, row)
    local eatsApple = newHead == apple

    -- Ohne Wachstum rückt der Schwanz im selben Schritt weiter und darf "überfahren" werden.
    if not eatsApple then
        local tail = table.remove(body, 1)
        occupied[tail] = nil
    end
    if occupied[newHead] then
        table.insert(body, newHead)
        dead = true
        FinishRound("AUTSCH!")
        return
    end

    table.insert(body, newHead)
    occupied[newHead] = true

    if eatsApple then
        applesEaten = applesEaten + 1
        score = score + APPLE_POINTS
        stepSeconds = math.max(MIN_STEP_SECONDS, START_STEP_SECONDS - applesEaten * STEP_SPEEDUP)
        Sounds.Play("hit")

        apple = RandomFreeCell()
        if not apple then
            FinishRound("PERFEKT!")
            return
        end
        if applesEaten % COIN_EVERY_APPLES == 0 and not coin then
            coin = RandomFreeCell()
            coinTimer = COIN_SECONDS
            Sounds.Play("chime")
        end
    end

    if coin and newHead == coin then
        score = score + COIN_POINTS
        coin = nil
        Sounds.Play("coin")
    end

    dirty = true
end

local function UpdateGame(elapsed)
    if coin then
        coinTimer = coinTimer - elapsed
        dirty = true
        if coinTimer <= 0 then
            coin = nil
        end
    end

    if waitingForInput then
        return
    end

    stepTimer = stepTimer + elapsed
    while stepTimer >= stepSeconds and state == "running" do
        stepTimer = stepTimer - stepSeconds
        Step()
    end
end

-- ---------------------------------------------------------------------------
-- Darstellung
-- ---------------------------------------------------------------------------

local function CreateText(parent, size)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(FONT, size, "")
    text:SetTextColor(1, 1, 1)
    return text
end

local function SetCellColor(index, color, alpha)
    cellViews[index]:SetColorTexture(color[1], color[2], color[3], alpha or color[4] or 1)
end

-- Augen sitzen am vorderen Rand des Kopfes, je nach Blickrichtung.
local function PlaceEyes(headIndex)
    local col, row = ToCell(headIndex)
    local left = BORDER + (col - 1) * CELL
    local top = BORDER + (row - 1) * CELL
    local delta = DIRECTIONS[direction]
    local positions
    if delta[1] ~= 0 then
        local x = delta[1] > 0 and CELL - 6 or 2
        positions = { { x, 3 }, { x, CELL - 7 } }
    else
        local y = delta[2] > 0 and CELL - 6 or 2
        positions = { { 3, y }, { CELL - 7, y } }
    end
    for index, eye in ipairs(eyes) do
        eye:SetPoint("TOPLEFT", board, "TOPLEFT", left + positions[index][1], -(top + positions[index][2]))
        eye:Show()
    end
end

local function Render()
    dirty = false

    for index = 1, COLS * ROWS do
        local col, row = ToCell(index)
        SetCellColor(index, EMPTY_COLORS[(col + row) % 2 + 1])
    end

    if apple then
        SetCellColor(apple, APPLE_COLOR)
    end
    if coin then
        local visible = coinTimer > COIN_BLINK_SECONDS or math.floor(coinTimer * 6) % 2 == 0
        if visible then
            SetCellColor(coin, COIN_COLOR)
        end
    end

    local length = #body
    for position, index in ipairs(body) do
        if position == length then
            SetCellColor(index, dead and DEAD_COLOR or HEAD_COLOR)
        else
            -- Farbverlauf vom Kopf (hell) zum Schwanz (dunkel)
            local t = length > 2 and (length - 1 - position) / (length - 2) or 0
            SetCellColor(index, {
                BODY_START_COLOR[1] + (BODY_END_COLOR[1] - BODY_START_COLOR[1]) * t,
                BODY_START_COLOR[2] + (BODY_END_COLOR[2] - BODY_START_COLOR[2]) * t,
                BODY_START_COLOR[3] + (BODY_END_COLOR[3] - BODY_START_COLOR[3]) * t,
            })
        end
    end
    if length > 0 then
        PlaceEyes(body[length])
    end

    scoreText:SetText(FormatNumber(score))
    lengthText:SetText("Länge " .. length)
    recordText:SetText("Rekord: " .. FormatNumber(math.max(GetHighscore(), score)))
    hintText:SetShown(state == "running" and waitingForInput)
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
            Snake.Pause()
        else
            Snake.Resume()
        end
        return
    end

    heldKeys[key] = true
    if waitingForInput then
        -- Die erste Taste startet die Schlange, nur rückwärts in sich selbst geht nicht.
        if action == OPPOSITE[direction] then
            return
        end
        waitingForInput = false
        stepTimer = stepSeconds
        Sounds.Play("start")
        if action ~= direction then
            table.insert(turnQueue, action)
        end
        dirty = true
        return
    end
    QueueTurn(action)
end

local function OnKeyUp(key)
    heldKeys[key] = nil
    SetPropagation(true)
end

-- ---------------------------------------------------------------------------
-- Aufbau
-- ---------------------------------------------------------------------------

local function CreateBoard()
    local hud = CreateFrame("Frame", nil, root)
    hud:SetSize(COLS * CELL + BORDER * 2, HUD_HEIGHT)
    hud:SetPoint("TOP", root, "TOP", 0, -8)

    scoreText = CreateText(hud, 16)
    scoreText:SetPoint("LEFT", hud, "LEFT", 2, 0)

    lengthText = CreateText(hud, 11)
    lengthText:SetPoint("LEFT", scoreText, "RIGHT", 12, -1)
    lengthText:SetTextColor(0.6, 0.85, 0.6)

    recordText = CreateText(hud, 11)
    recordText:SetPoint("RIGHT", hud, "RIGHT", -2, 0)
    recordText:SetTextColor(1, 0.82, 0.2)

    board = CreateFrame("Frame", nil, root, "BackdropTemplate")
    board:SetSize(COLS * CELL + BORDER * 2, ROWS * CELL + BORDER * 2)
    board:SetPoint("TOP", hud, "BOTTOM", 0, -4)
    board:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = BORDER })
    board:SetBackdropColor(0.02, 0.03, 0.02, 0.95)
    board:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)

    for index = 1, COLS * ROWS do
        local col, row = ToCell(index)
        local texture = board:CreateTexture(nil, "ARTWORK", nil, 1)
        texture:SetSize(CELL - 1, CELL - 1)
        texture:SetPoint("TOPLEFT", board, "TOPLEFT", BORDER + (col - 1) * CELL, -(BORDER + (row - 1) * CELL))
        cellViews[index] = texture
    end

    for index = 1, 2 do
        local eye = board:CreateTexture(nil, "ARTWORK", nil, 3)
        eye:SetSize(4, 4)
        eye:SetColorTexture(0.05, 0.05, 0.05, 1)
        eye:Hide()
        eyes[index] = eye
    end

    hintText = CreateText(board, 12)
    hintText:SetPoint("CENTER", board, "CENTER", 0, -60)
    hintText:SetText("Drück eine Richtungstaste (Pfeile / WASD)")

    overlay = CreateFrame("Frame", nil, board)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(board:GetFrameLevel() + 10)
    local overlayBackground = overlay:CreateTexture(nil, "BACKGROUND")
    overlayBackground:SetAllPoints()
    overlayBackground:SetColorTexture(0, 0, 0, 0.72)

    overlayTitle = CreateText(overlay, 24)
    overlayTitle:SetPoint("CENTER", overlay, "CENTER", 0, 50)
    overlayTitle:SetTextColor(1, 0.84, 0.0)

    overlayText = CreateText(overlay, 12)
    overlayText:SetPoint("TOP", overlayTitle, "BOTTOM", 0, -12)
    overlayText:SetWidth(COLS * CELL - 20)

    overlayButton = CreateFrame("Button", nil, overlay, "UIPanelButtonTemplate")
    overlayButton:SetSize(120, 24)
    overlayButton:SetPoint("TOP", overlayText, "BOTTOM", 0, -16)
    overlay:Hide()
end

function Snake.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    CreateBoard()

    root:SetScript("OnKeyDown", function(_, key)
        OnKeyDown(key)
    end)
    root:SetScript("OnKeyUp", function(_, key)
        OnKeyUp(key)
    end)
    root:SetScript("OnHide", function()
        wipe(heldKeys)
    end)
    root:SetScript("OnUpdate", function(_, elapsed)
        if keyboardEnabled ~= WantsKeyboard() then
            RefreshKeyboard()
        end
        if state == "running" then
            UpdateGame(math.min(elapsed, 0.25))
        end
        if dirty then
            Render()
        end
    end)

    return root
end

-- ---------------------------------------------------------------------------
-- Schnittstelle für das Flugspiele-Menü
-- ---------------------------------------------------------------------------

FinishRound = function(title)
    state = "over"
    turnQueue = {}
    coin = nil
    dirty = true
    wipe(heldKeys)

    local isRecord = SaveResult()
    if isRecord then
        Sounds.Play("record")
    else
        Sounds.Play(dead and "gameOver" or "win")
    end
    local text = "Punkte: " .. FormatNumber(score) .. "\nLänge: " .. #body
    if isRecord then
        text = text .. "\n\n|cffffd100Neuer Rekord!|r"
    end
    ShowOverlay(title, text, "Nochmal", function()
        Snake.Start(mode)
    end)
    RefreshKeyboard()
end

function Snake.Start(modeId)
    mode = modeId == "wrap" and "wrap" or "classic"
    body = {}
    occupied = {}
    turnQueue = {}
    direction = "right"
    waitingForInput = true
    stepTimer = 0
    stepSeconds = START_STEP_SECONDS
    applesEaten = 0
    score = 0
    coin = nil
    dead = false
    resultSaved = false
    wipe(heldKeys)

    local startRow = math.floor(ROWS / 2)
    local startCol = math.floor(COLS / 2) - START_LENGTH
    for offset = 1, START_LENGTH do
        local index = ToIndex(startCol + offset, startRow)
        table.insert(body, index)
        occupied[index] = true
    end
    apple = RandomFreeCell()

    state = "running"
    overlay:Hide()
    dirty = true
    RefreshKeyboard()
end

function Snake.Pause()
    if state ~= "running" then
        return
    end
    state = "paused"
    wipe(heldKeys)
    Sounds.Play("pause")
    ShowOverlay("PAUSE", "Drücke P oder klicke auf Weiter.", "Weiter", function()
        Snake.Resume()
    end)
end

function Snake.Resume()
    if state ~= "paused" then
        return
    end
    state = "running"
    overlay:Hide()
    dirty = true
    Sounds.Play("resume")
end

function Snake.IsPaused()
    return state == "paused"
end

function Snake.Stop(reason)
    if state == "running" or state == "paused" then
        local isRecord = SaveResult()
        if reason == "flightEnded" and score > 0 then
            print(PREFIX .. "Gelandet! Snake beendet mit " .. FormatNumber(score) .. " Punkten (Länge " .. #body .. ")" ..
                (isRecord and " - neuer Rekord!" or "."))
        end
    end

    state = "idle"
    wipe(heldKeys)
    if overlay then
        overlay:Hide()
    end
    if root then
        RefreshKeyboard()
    end
end

table.insert(addonTable.FlightGames, {
    id = GAME_ID,
    title = "Snake",
    description = "Fressen, wachsen, nicht crashen.",
    accent = { 0.9, 0.58, 0.28 },
    modes = {
        { id = "classic", title = "Klassisch" },
        { id = "wrap", title = "Ohne Wände" },
    },
    scoreLabel = "PUNKTE",
    secondaryLabel = "LÄNGE",
    module = Snake,
})
