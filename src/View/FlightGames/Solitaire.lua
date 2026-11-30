local addonName, addonTable = ...

-- Solitär (Klondike): Karten auf die vier Ablagestapel bringen, sortiert von Ass bis König.
-- Bedienung mit der Maus: Karten ziehen und ablegen, ein einfacher Klick legt die Karte
-- automatisch an die beste passende Stelle, Rechtsklick legt sie auf einen Ablagestapel.
-- Modi: "draw1" (eine Karte vom Stapel ziehen) und "draw3" (drei Karten).
local Solitaire = {}
addonTable.SolitaireGame = Solitaire

local GAME_ID = "solitaire"

-- Layout (y wächst nach unten, alles relativ zur linken oberen Ecke des Spielfelds)
local FIELD_WIDTH = 348
local FIELD_HEIGHT = 446
local FIELD_BORDER = 2
local CARD_WIDTH = 44
local CARD_HEIGHT = 62
local CARD_GAP = 5
local MARGIN = (FIELD_WIDTH - 7 * CARD_WIDTH - 6 * CARD_GAP) / 2
local TOP_Y = 8
local TABLEAU_Y = TOP_Y + CARD_HEIGHT + 12
local HUD_HEIGHT = 26
local DOWN_OFFSET = 6           -- Abstand verdeckter Karten in den Reihen
local UP_OFFSET = 16            -- Abstand aufgedeckter Karten, wird bei langen Reihen gestaucht
local MIN_UP_OFFSET = 9
local WASTE_FAN_OFFSET = 13
local DRAG_THRESHOLD = 4

-- Wertung (angelehnt an die klassische Windows-Wertung)
local POINTS_TO_FOUNDATION = 10
local POINTS_WASTE_TO_TABLEAU = 5
local POINTS_TURN_OVER = 5
local POINTS_FOUNDATION_TO_TABLEAU = -15
local RECYCLE_PENALTY = { draw1 = 100, draw3 = 20 }
local TIME_BONUS_FACTOR = 700000    -- Bonus beim Gewinn: Faktor / Sekunden (ab 30 Sekunden)
local TIME_BONUS_MIN_SECONDS = 30
local AUTO_FINISH_STEP = 0.07

-- Darstellung
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = "Fonts\\FRIZQT__.TTF"
local TABLE_COLOR = { 0.05, 0.32, 0.18 }
local FACE_COLOR = { 0.97, 0.96, 0.92 }
local BACK_COLOR = { 0.0, 0.3, 0.62 }
local BACK_TRIM_COLOR = { 1.0, 0.84, 0.0 }
local RED = { 0.85, 0.1, 0.12 }
local BLACK = { 0.1, 0.1, 0.12 }
local RANK_NAMES = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "B", "D", "K" }
local Sounds = addonTable.FlightSounds
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

-- Farben: 1 Herz, 2 Karo (rot), 3 Pik, 4 Kreuz (schwarz). Die WoW-Schriften enthalten die
-- Kartensymbole nicht sicher, daher werden sie als 7x7-Pixelgrafik gezeichnet.
local SUIT_PATTERNS = {
    {
        ".XX.XX.",
        "XXXXXXX",
        "XXXXXXX",
        "XXXXXXX",
        ".XXXXX.",
        "..XXX..",
        "...X...",
    },
    {
        "...X...",
        "..XXX..",
        ".XXXXX.",
        "XXXXXXX",
        ".XXXXX.",
        "..XXX..",
        "...X...",
    },
    {
        "...X...",
        "..XXX..",
        ".XXXXX.",
        "XXXXXXX",
        "XXXXXXX",
        "...X...",
        "..XXX..",
    },
    {
        "..XXX..",
        "..XXX..",
        "XXXXXXX",
        "XXXXXXX",
        "XX.X.XX",
        "...X...",
        "..XXX..",
    },
}

-- Darstellung
local root
local field
local scoreText
local timeText
local recordText
local stockLabel
local overlay
local overlayTitle
local overlayText
local overlayButton
local cards = {}                -- alle 52 Karten, jede mit fester Ansicht

-- Zustand
local state = "idle"            -- idle | running | paused | over
local mode = "draw1"
local stock
local waste
local foundations = {}
local tableau = {}
local allPiles = {}
local score = 0
local seconds = 0
local shownSecond
local moved = false             -- wurde in dieser Runde schon etwas gemacht?
local drag
local autoFinishing = false
local autoFinishTimer = 0
local resultSaved = false

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

local function FormatTime(totalSeconds)
    return string.format("%d:%02d", math.floor(totalSeconds / 60), math.floor(totalSeconds % 60))
end

local function ColumnX(column)
    return MARGIN + (column - 1) * (CARD_WIDTH + CARD_GAP)
end

local function IsRed(card)
    return card.suit <= 2
end

local function TopCard(pile)
    return pile.cards[#pile.cards]
end

local function IndexOf(card)
    for index, other in ipairs(card.pile.cards) do
        if other == card then
            return index
        end
    end
end

local function CountFoundationCards()
    local count = 0
    for _, pile in ipairs(foundations) do
        count = count + #pile.cards
    end
    return count
end

local function AddScore(points)
    score = math.max(0, score + points)
end

local function GetHighscore()
    return addonTable.Leaderboard.GetPersonalBest(GAME_ID, mode)
end

local function SaveResult()
    if resultSaved or not moved then
        return false
    end
    resultSaved = true
    return addonTable.Leaderboard.SubmitScore(GAME_ID, mode, score, CountFoundationCards())
end

local function GetCursorInField()
    local x, y = GetCursorPosition()
    local scale = field:GetEffectiveScale()
    return x / scale - field:GetLeft(), field:GetTop() - y / scale
end

-- ---------------------------------------------------------------------------
-- Regeln
-- ---------------------------------------------------------------------------

local function CanPlaceOnFoundation(card, pile)
    local top = TopCard(pile)
    if not top then
        return card.rank == 1
    end
    return top.suit == card.suit and top.rank + 1 == card.rank
end

local function CanPlaceOnTableau(card, pile)
    local top = TopCard(pile)
    if not top then
        return card.rank == 13
    end
    return top.faceUp and IsRed(top) ~= IsRed(card) and top.rank == card.rank + 1
end

-- Nur aufgedeckte Karten, die oben liegen (bzw. in einer Reihe samt allem darüber) dürfen bewegt werden.
local function CanPickUp(pile, index)
    local card = pile.cards[index]
    if not card or not card.faceUp then
        return false
    end
    if pile.kind == "tableau" then
        return true
    end
    return pile.kind ~= "stock" and index == #pile.cards
end

local function IsMoveValid(fromPile, index, toPile)
    if fromPile == toPile or not CanPickUp(fromPile, index) then
        return false
    end
    local card = fromPile.cards[index]
    if toPile.kind == "foundation" then
        return index == #fromPile.cards and fromPile.kind ~= "foundation" and CanPlaceOnFoundation(card, toPile)
    elseif toPile.kind == "tableau" then
        return CanPlaceOnTableau(card, toPile)
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Spiellogik
-- ---------------------------------------------------------------------------

local Layout
local CheckFinished

local function MoveCards(fromPile, index, toPile)
    local count = #fromPile.cards - index + 1
    for _ = 1, count do
        local card = table.remove(fromPile.cards, index)
        card.pile = toPile
        table.insert(toPile.cards, card)
    end

    if toPile.kind == "foundation" then
        AddScore(POINTS_TO_FOUNDATION)
    elseif fromPile.kind == "waste" then
        AddScore(POINTS_WASTE_TO_TABLEAU)
    elseif fromPile.kind == "foundation" then
        AddScore(POINTS_FOUNDATION_TO_TABLEAU)
    end

    local newTop = TopCard(fromPile)
    local flipped = false
    if fromPile.kind == "tableau" and newTop and not newTop.faceUp then
        newTop.faceUp = true
        flipped = true
        AddScore(POINTS_TURN_OVER)
    end

    moved = true
    if toPile.kind == "foundation" then
        Sounds.Play("cardFoundation")
    else
        Sounds.Play("cardPlace")
    end
    if flipped then
        Sounds.Play("cardFlip")
    end
    CheckFinished()
end

local function TryMove(fromPile, index, toPile)
    if not IsMoveValid(fromPile, index, toPile) then
        return false
    end
    MoveCards(fromPile, index, toPile)
    return true
end

local function TryMoveToFoundation(fromPile, index)
    if index ~= #fromPile.cards then
        return false
    end
    for _, foundation in ipairs(foundations) do
        if TryMove(fromPile, index, foundation) then
            return true
        end
    end
    return false
end

-- Einfacher Klick: erst Ablagestapel, dann eine passende Reihe, zuletzt (nur für Könige) eine leere Reihe.
local function AutoMove(fromPile, index)
    if TryMoveToFoundation(fromPile, index) then
        return true
    end
    for _, pile in ipairs(tableau) do
        if #pile.cards > 0 and TryMove(fromPile, index, pile) then
            return true
        end
    end
    -- Ein König, der schon ganz unten in einer Reihe liegt, muss nicht in eine andere leere Reihe.
    if not (fromPile.kind == "tableau" and index == 1) then
        for _, pile in ipairs(tableau) do
            if #pile.cards == 0 and TryMove(fromPile, index, pile) then
                return true
            end
        end
    end
    return false
end

local function DrawFromStock()
    if #stock.cards == 0 then
        if #waste.cards == 0 then
            return
        end
        for index = #waste.cards, 1, -1 do
            local card = table.remove(waste.cards, index)
            card.faceUp = false
            card.pile = stock
            table.insert(stock.cards, card)
        end
        AddScore(-RECYCLE_PENALTY[mode])
        Sounds.Play("deckRecycle")
    else
        Sounds.Play("cardDraw")
        local count = mode == "draw3" and 3 or 1
        for _ = 1, math.min(count, #stock.cards) do
            local card = table.remove(stock.cards)
            card.faceUp = true
            card.pile = waste
            table.insert(waste.cards, card)
        end
    end
    moved = true
    CheckFinished()
end

-- Liegen alle Karten offen in den Reihen, räumt das Spiel den Rest selbst ab.
local function CanAutoFinish()
    if #stock.cards > 0 or #waste.cards > 0 then
        return false
    end
    for _, pile in ipairs(tableau) do
        for _, card in ipairs(pile.cards) do
            if not card.faceUp then
                return false
            end
        end
    end
    return true
end

local function AutoFinishStep()
    local best
    for _, pile in ipairs(tableau) do
        local top = TopCard(pile)
        if top and (not best or top.rank < best.card.rank) then
            for _, foundation in ipairs(foundations) do
                if CanPlaceOnFoundation(top, foundation) then
                    best = { card = top, pile = pile, foundation = foundation }
                    break
                end
            end
        end
    end
    if best then
        MoveCards(best.pile, #best.pile.cards, best.foundation)
    else
        autoFinishing = false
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

-- Zeichnet ein Kartensymbol als Pixelgrafik. Zusammenhängende Pixel einer Zeile werden zu
-- einer Textur zusammengefasst, damit es nicht zu viele werden.
local function CreateSuitGlyph(parent, suit, pixel, x, y, color)
    local textures = {}
    for row, line in ipairs(SUIT_PATTERNS[suit]) do
        local column = 1
        while column <= #line do
            if line:sub(column, column) == "X" then
                local runEnd = column
                while runEnd < #line and line:sub(runEnd + 1, runEnd + 1) == "X" do
                    runEnd = runEnd + 1
                end
                local texture = parent:CreateTexture(nil, "ARTWORK", nil, 2)
                texture:SetColorTexture(color[1], color[2], color[3], 1)
                texture:SetSize((runEnd - column + 1) * pixel, pixel)
                texture:SetPoint("TOPLEFT", parent, "TOPLEFT", x + (column - 1) * pixel, -(y + (row - 1) * pixel))
                table.insert(textures, texture)
                column = runEnd + 1
            else
                column = column + 1
            end
        end
    end
    return textures
end

local function SetCardFaceUp(view, faceUp)
    view.face:SetShown(faceUp)
    view.rankText:SetShown(faceUp)
    for _, texture in ipairs(view.faceParts) do
        texture:SetShown(faceUp)
    end
    view.back:SetShown(not faceUp)
    view.backTrim:SetShown(not faceUp)
    view.backInner:SetShown(not faceUp)
end

local function PlaceCard(card, x, y, level)
    card.x, card.y = x, y
    card.view:SetPoint("TOPLEFT", field, "TOPLEFT", x, -y)
    card.view:SetFrameLevel(level)
    SetCardFaceUp(card.view, card.faceUp)
end

local function GetTableauOffsets(pile)
    local downCount, upCount = 0, 0
    for _, card in ipairs(pile.cards) do
        if card.faceUp then
            upCount = upCount + 1
        else
            downCount = downCount + 1
        end
    end
    local available = FIELD_HEIGHT - HUD_HEIGHT - TABLEAU_Y - CARD_HEIGHT - downCount * DOWN_OFFSET
    local upOffset = UP_OFFSET
    if upCount > 1 then
        upOffset = math.max(MIN_UP_OFFSET, math.min(UP_OFFSET, available / (upCount - 1)))
    end
    return upOffset
end

Layout = function()
    local baseLevel = field:GetFrameLevel() + 5

    for index, card in ipairs(stock.cards) do
        PlaceCard(card, ColumnX(1), TOP_Y, baseLevel + index)
    end
    stockLabel:SetShown(#stock.cards == 0 and #waste.cards > 0)

    -- Bei "Zieh 3" werden die obersten drei Karten aufgefächert.
    local fanCount = mode == "draw3" and math.min(3, #waste.cards) or 1
    for index, card in ipairs(waste.cards) do
        local fanPosition = math.max(0, index - (#waste.cards - fanCount) - 1)
        PlaceCard(card, ColumnX(2) + fanPosition * WASTE_FAN_OFFSET, TOP_Y, baseLevel + index)
    end

    for foundationIndex, pile in ipairs(foundations) do
        for index, card in ipairs(pile.cards) do
            PlaceCard(card, ColumnX(3 + foundationIndex), TOP_Y, baseLevel + index)
        end
    end

    for column, pile in ipairs(tableau) do
        local upOffset = GetTableauOffsets(pile)
        local y = TABLEAU_Y
        for index, card in ipairs(pile.cards) do
            PlaceCard(card, ColumnX(column), y, baseLevel + index)
            y = y + (card.faceUp and upOffset or DOWN_OFFSET)
        end
    end
end

local function UpdateHud()
    scoreText:SetText("Punkte: " .. FormatNumber(score))
    recordText:SetText("Rekord: " .. FormatNumber(math.max(GetHighscore(), score)))
end

local function ShowOverlay(title, text, buttonText, onClick)
    overlayTitle:SetText(title)
    overlayText:SetText(text)
    overlayButton:SetText(buttonText)
    overlayButton:SetScript("OnClick", onClick)
    overlay:Show()
end

-- ---------------------------------------------------------------------------
-- Maus
-- ---------------------------------------------------------------------------

local function FindDropTarget(x, y)
    if y < TABLEAU_Y - 6 then
        for index, pile in ipairs(foundations) do
            local left = ColumnX(3 + index)
            if x >= left - CARD_GAP / 2 and x <= left + CARD_WIDTH + CARD_GAP / 2 then
                return pile
            end
        end
        return nil
    end
    for column, pile in ipairs(tableau) do
        local left = ColumnX(column)
        if x >= left - CARD_GAP / 2 and x <= left + CARD_WIDTH + CARD_GAP / 2 then
            return pile
        end
    end
    return nil
end

local function OnCardMouseDown(card, button)
    if state ~= "running" or autoFinishing or drag then
        return
    end
    local pile = card.pile
    local index = IndexOf(card)

    if pile.kind == "stock" then
        DrawFromStock()
        Layout()
        UpdateHud()
        return
    end
    if button == "RightButton" then
        if TryMoveToFoundation(pile, index) then
            Layout()
            UpdateHud()
        end
        return
    end
    if button ~= "LeftButton" or not CanPickUp(pile, index) then
        return
    end

    local x, y = GetCursorInField()
    drag = {
        pile = pile,
        index = index,
        startX = x,
        startY = y,
        offsetX = x - card.x,
        offsetY = y - card.y,
        moved = false,
    }
end

local function OnCardMouseUp(button)
    if not drag or button ~= "LeftButton" then
        return
    end
    local current = drag
    drag = nil

    if current.moved then
        local target = FindDropTarget(GetCursorInField())
        if target then
            TryMove(current.pile, current.index, target)
        end
    else
        AutoMove(current.pile, current.index)
    end
    Layout()
    UpdateHud()
end

local function UpdateDrag()
    local x, y = GetCursorInField()
    if not drag.moved then
        if math.abs(x - drag.startX) + math.abs(y - drag.startY) < DRAG_THRESHOLD then
            return
        end
        drag.moved = true
    end

    local level = field:GetFrameLevel() + 200
    local cardsInPile = drag.pile.cards
    for index = drag.index, #cardsInPile do
        local card = cardsInPile[index]
        card.view:SetPoint("TOPLEFT", field, "TOPLEFT",
            x - drag.offsetX, -(y - drag.offsetY + (index - drag.index) * UP_OFFSET))
        card.view:SetFrameLevel(level + index)
    end
end

local function CancelDrag()
    if drag then
        drag = nil
        Layout()
    end
end

-- ---------------------------------------------------------------------------
-- Aufbau
-- ---------------------------------------------------------------------------

local function CreateCard(suit, rank)
    local card = { suit = suit, rank = rank, faceUp = false, x = 0, y = 0 }
    local color = suit <= 2 and RED or BLACK

    local view = CreateFrame("Frame", nil, field)
    view:SetSize(CARD_WIDTH, CARD_HEIGHT)
    view:EnableMouse(true)

    local edge = view:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    edge:SetColorTexture(0.08, 0.08, 0.1, 1)

    view.face = view:CreateTexture(nil, "BORDER")
    view.face:SetPoint("TOPLEFT", view, "TOPLEFT", 1, -1)
    view.face:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -1, 1)
    view.face:SetColorTexture(FACE_COLOR[1], FACE_COLOR[2], FACE_COLOR[3], 1)

    view.back = view:CreateTexture(nil, "BORDER")
    view.back:SetPoint("TOPLEFT", view, "TOPLEFT", 1, -1)
    view.back:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -1, 1)
    view.back:SetColorTexture(BACK_COLOR[1], BACK_COLOR[2], BACK_COLOR[3], 1)

    view.backTrim = view:CreateTexture(nil, "ARTWORK", nil, 0)
    view.backTrim:SetPoint("TOPLEFT", view, "TOPLEFT", 4, -4)
    view.backTrim:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -4, 4)
    view.backTrim:SetColorTexture(BACK_TRIM_COLOR[1], BACK_TRIM_COLOR[2], BACK_TRIM_COLOR[3], 1)

    view.backInner = view:CreateTexture(nil, "ARTWORK", nil, 1)
    view.backInner:SetPoint("TOPLEFT", view, "TOPLEFT", 6, -6)
    view.backInner:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -6, 6)
    view.backInner:SetColorTexture(BACK_COLOR[1], BACK_COLOR[2], BACK_COLOR[3], 1)

    view.rankText = CreateText(view, 12)
    view.rankText:SetPoint("TOPLEFT", view, "TOPLEFT", 3, -3)
    view.rankText:SetTextColor(color[1], color[2], color[3])
    view.rankText:SetText(RANK_NAMES[rank])

    -- Kleines Symbol oben rechts (bleibt in überlappenden Reihen sichtbar), großes in der Mitte.
    view.faceParts = CreateSuitGlyph(view, suit, 2, CARD_WIDTH - 17, 3, color)
    for _, texture in ipairs(CreateSuitGlyph(view, suit, 3, (CARD_WIDTH - 21) / 2, 28, color)) do
        table.insert(view.faceParts, texture)
    end

    view:SetScript("OnMouseDown", function(_, button)
        OnCardMouseDown(card, button)
    end)
    view:SetScript("OnMouseUp", function(_, button)
        OnCardMouseUp(button)
    end)

    card.view = view
    return card
end

local function CreateSlot(x, y, label)
    local slot = CreateFrame("Frame", nil, field)
    slot:SetSize(CARD_WIDTH, CARD_HEIGHT)
    slot:SetPoint("TOPLEFT", field, "TOPLEFT", x, -y)

    local outline = slot:CreateTexture(nil, "BACKGROUND", nil, 1)
    outline:SetAllPoints()
    outline:SetColorTexture(1, 1, 1, 0.18)
    local inner = slot:CreateTexture(nil, "BACKGROUND", nil, 2)
    inner:SetPoint("TOPLEFT", slot, "TOPLEFT", 1, -1)
    inner:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -1, 1)
    inner:SetColorTexture(TABLE_COLOR[1], TABLE_COLOR[2], TABLE_COLOR[3], 1)

    if label then
        local text = CreateText(slot, 14)
        text:SetPoint("CENTER")
        text:SetTextColor(1, 1, 1, 0.25)
        text:SetText(label)
    end
    return slot
end

local function CreatePile(kind)
    local pile = { kind = kind, cards = {} }
    table.insert(allPiles, pile)
    return pile
end

local function CreateTable()
    local border = CreateFrame("Frame", nil, root, "BackdropTemplate")
    border:SetSize(FIELD_WIDTH + FIELD_BORDER * 2, FIELD_HEIGHT + FIELD_BORDER * 2)
    border:SetPoint("TOP", root, "TOP", 0, -10)
    border:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = FIELD_BORDER })
    border:SetBackdropColor(TABLE_COLOR[1], TABLE_COLOR[2], TABLE_COLOR[3], 1)
    border:SetBackdropBorderColor(0.0, 0.33, 0.66, 1)

    field = CreateFrame("Frame", nil, border)
    field:SetSize(FIELD_WIDTH, FIELD_HEIGHT)
    field:SetPoint("CENTER")

    stock = CreatePile("stock")
    waste = CreatePile("waste")
    for index = 1, 4 do
        foundations[index] = CreatePile("foundation")
    end
    for index = 1, 7 do
        tableau[index] = CreatePile("tableau")
    end

    -- Ein Klick auf den leeren Nachziehstapel dreht den Ablagestapel wieder um.
    local stockSlot = CreateSlot(ColumnX(1), TOP_Y)
    stockSlot:EnableMouse(true)
    stockSlot:SetScript("OnMouseDown", function()
        if state == "running" and not autoFinishing and #stock.cards == 0 then
            DrawFromStock()
            Layout()
            UpdateHud()
        end
    end)
    stockLabel = CreateText(stockSlot, 10)
    stockLabel:SetPoint("CENTER")
    stockLabel:SetTextColor(1, 1, 1, 0.6)
    stockLabel:SetText("Wenden")

    CreateSlot(ColumnX(2), TOP_Y)
    for index = 1, 4 do
        CreateSlot(ColumnX(3 + index), TOP_Y, "A")
    end
    for column = 1, 7 do
        CreateSlot(ColumnX(column), TABLEAU_Y, "K")
    end

    for suit = 1, 4 do
        for rank = 1, 13 do
            table.insert(cards, CreateCard(suit, rank))
        end
    end

    local hud = CreateFrame("Frame", nil, field)
    hud:SetPoint("BOTTOMLEFT", field, "BOTTOMLEFT", 0, 0)
    hud:SetPoint("BOTTOMRIGHT", field, "BOTTOMRIGHT", 0, 0)
    hud:SetHeight(HUD_HEIGHT)
    hud:SetFrameLevel(field:GetFrameLevel() + 2)
    local hudBackground = hud:CreateTexture(nil, "BACKGROUND")
    hudBackground:SetAllPoints()
    hudBackground:SetColorTexture(0, 0, 0, 0.35)

    scoreText = CreateText(hud, 11)
    scoreText:SetPoint("LEFT", hud, "LEFT", 8, 0)

    timeText = CreateText(hud, 11)
    timeText:SetPoint("LEFT", hud, "LEFT", 112, 0)

    recordText = CreateText(hud, 11)
    recordText:SetPoint("LEFT", hud, "LEFT", 168, 0)
    recordText:SetTextColor(1, 0.82, 0.2)

    local newGameButton = CreateFrame("Button", nil, hud, "UIPanelButtonTemplate")
    newGameButton:SetSize(56, 20)
    newGameButton:SetPoint("RIGHT", hud, "RIGHT", -4, 0)
    newGameButton:SetText("Neu")
    newGameButton:SetScript("OnClick", function()
        Solitaire.Start(mode)
    end)

    overlay = CreateFrame("Frame", nil, border)
    overlay:SetAllPoints(field)
    overlay:SetFrameLevel(field:GetFrameLevel() + 400)
    overlay:EnableMouse(true)   -- verhindert Klicks auf die Karten darunter
    local overlayBackground = overlay:CreateTexture(nil, "BACKGROUND")
    overlayBackground:SetAllPoints()
    overlayBackground:SetColorTexture(0, 0, 0, 0.75)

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

function Solitaire.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    CreateTable()

    root:SetScript("OnHide", CancelDrag)
    root:SetScript("OnUpdate", function(_, elapsed)
        if state ~= "running" then
            return
        end

        seconds = seconds + elapsed
        local second = math.floor(seconds)
        if second ~= shownSecond then
            shownSecond = second
            timeText:SetText(FormatTime(second))
        end

        if drag then
            -- Geht die Maustaste außerhalb des Fensters los, kommt kein OnMouseUp an.
            if not IsMouseButtonDown("LeftButton") then
                OnCardMouseUp("LeftButton")
            else
                UpdateDrag()
            end
        end

        if autoFinishing then
            autoFinishTimer = autoFinishTimer - elapsed
            if autoFinishTimer <= 0 then
                autoFinishTimer = AUTO_FINISH_STEP
                AutoFinishStep()
                Layout()
                UpdateHud()
            end
        end
    end)

    return root
end

-- ---------------------------------------------------------------------------
-- Schnittstelle für das Flugspiele-Menü
-- ---------------------------------------------------------------------------

CheckFinished = function()
    if CountFoundationCards() == 52 then
        state = "over"
        autoFinishing = false
        drag = nil

        local bonus = 0
        if seconds >= TIME_BONUS_MIN_SECONDS then
            bonus = math.floor(TIME_BONUS_FACTOR / seconds)
        end
        AddScore(bonus)
        local isRecord = SaveResult()
        Sounds.Play(isRecord and "record" or "win")

        local text = "Zeit: " .. FormatTime(seconds) .. "\nZeitbonus: " .. FormatNumber(bonus) ..
            "\nPunkte: " .. FormatNumber(score)
        if isRecord then
            text = text .. "\n\n|cffffd100Neuer Rekord!|r"
        end
        ShowOverlay("GEWONNEN!", text, "Neues Spiel", function()
            Solitaire.Start(mode)
        end)
        UpdateHud()
    elseif not autoFinishing and CanAutoFinish() then
        autoFinishing = true
        autoFinishTimer = AUTO_FINISH_STEP
    end
end

function Solitaire.Start(modeId)
    -- Ein angefangenes Spiel zählt mit seinem bisherigen Stand.
    if state == "running" or state == "paused" then
        SaveResult()
    end

    mode = modeId == "draw3" and "draw3" or "draw1"
    score = 0
    seconds = 0
    shownSecond = nil
    moved = false
    drag = nil
    autoFinishing = false
    resultSaved = false
    for _, pile in ipairs(allPiles) do
        pile.cards = {}
    end

    local deck = {}
    for index, card in ipairs(cards) do
        card.faceUp = false
        deck[index] = card
    end
    for index = #deck, 2, -1 do
        local other = math.random(index)
        deck[index], deck[other] = deck[other], deck[index]
    end

    -- Reihe n bekommt n Karten, die oberste liegt offen.
    local nextCard = 1
    for column = 1, 7 do
        for row = 1, column do
            local card = deck[nextCard]
            nextCard = nextCard + 1
            card.pile = tableau[column]
            card.faceUp = row == column
            table.insert(tableau[column].cards, card)
        end
    end
    for index = #deck, nextCard, -1 do
        local card = deck[index]
        card.pile = stock
        table.insert(stock.cards, card)
    end

    state = "running"
    overlay:Hide()
    Sounds.Play("shuffle")
    timeText:SetText(FormatTime(0))
    Layout()
    UpdateHud()
end

function Solitaire.Pause()
    if state ~= "running" then
        return
    end
    CancelDrag()
    state = "paused"
    Sounds.Play("pause")
    ShowOverlay("PAUSE", "Die Zeit ist angehalten.", "Weiter", function()
        Solitaire.Resume()
    end)
end

function Solitaire.Resume()
    if state ~= "paused" then
        return
    end
    state = "running"
    overlay:Hide()
    Sounds.Play("resume")
end

function Solitaire.IsPaused()
    return state == "paused"
end

function Solitaire.Stop(reason)
    if state == "running" or state == "paused" then
        local isRecord = SaveResult()
        if reason == "flightEnded" and score > 0 then
            print(PREFIX .. "Gelandet! Solitär beendet mit " .. FormatNumber(score) .. " Punkten (" ..
                CountFoundationCards() .. " Karten abgelegt)" .. (isRecord and " - neuer Rekord!" or "."))
        end
    end

    state = "idle"
    drag = nil
    autoFinishing = false
    if overlay then
        overlay:Hide()
    end
end

table.insert(addonTable.FlightGames, {
    id = GAME_ID,
    title = "Solitär",
    description = "Klassische Patience.",
    accent = { 0.85, 0.38, 0.42 },
    modes = {
        { id = "draw1", title = "Zieh 1" },
        { id = "draw3", title = "Zieh 3" },
    },
    scoreLabel = "PUNKTE",
    secondaryLabel = "KARTEN",
    module = Solitaire,
})
