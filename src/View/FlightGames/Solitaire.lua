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
local CARD_RADIUS = 4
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

-- Animation
local ANIM_SPEED = 16           -- exponentielles Nachziehen der Kartenposition
local ANIM_MIN_SPEED = 260      -- Mindestgeschwindigkeit in Pixel/Sekunde, damit Karten sauber ankommen
local DEAL_START_DELAY = 0.15
local DEAL_STEP = 0.032
local WIN_OVERLAY_DELAY = 0.7
local FLY_LEVEL_BONUS = 150     -- fliegende Karten liegen über allen ruhenden
local DRAG_LEVEL_BONUS = 250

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
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local FONT = "Fonts\\FRIZQT__.TTF"
local CARD_FONT = "Fonts\\ARIALN.TTF"
local DIAMOND_ROTATION = math.pi / 4
local SQRT2 = math.sqrt(2)

local FELT_LIGHT = { 0.07, 0.40, 0.23 }
local FELT_DARK = { 0.02, 0.20, 0.11 }
local FRAME_BLUE = { 0.0, 0.33, 0.66 }
local GOLD = { 1.0, 0.82, 0.25 }
local CARD_EDGE = { 0.2, 0.2, 0.24, 1 }
local FACE_COLOR = { 0.99, 0.98, 0.95, 1 }
local BACK_COLOR = { 0.06, 0.24, 0.52, 1 }
local BACK_LIGHT = { 0.14, 0.42, 0.78 }
local BACK_DARK = { 0.03, 0.14, 0.34 }
local RED = { 0.82, 0.08, 0.12, 1 }
local BLACK = { 0.1, 0.1, 0.13, 1 }
local HOVER_GLOW = { 1, 1, 1, 0.55 }
local TARGET_GLOW = { 1.0, 0.82, 0.2, 0.95 }
local LABEL_COLOR = { 0.62, 0.72, 0.82 }

local RANK_NAMES = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "B", "D", "K" }
local Sounds = addonTable.FlightSounds
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

-- Darstellung
local root
local field
local scoreValue
local timeValue
local recordValue
local stockRing
local stockLabel
local overlay
local overlayPanel
local overlayTitle
local overlayText
local overlayButton
local cards = {}                -- alle 52 Karten, jede mit fester Ansicht
local highlights = {}           -- aktuell leuchtende Rahmen: hover / target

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
local dealing = false
local started = false           -- erst nach dem ersten Austeilen haben die Karten eine Position
local autoFinishing = false
local autoFinishTimer = 0
local resultSaved = false
local pendingOverlay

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
-- Zeichenbausteine
-- ---------------------------------------------------------------------------

local function CreateText(parent, size, flags, font)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(font or FONT, size, flags or "")
    text:SetTextColor(1, 1, 1)
    return text
end

local function NewTexture(parent, layer, sublevel, color, path)
    local texture = parent:CreateTexture(nil, layer, nil, sublevel)
    texture:SetTexture(path or WHITE)
    texture:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
    return texture
end

local function SetShownAll(parts, shown)
    for _, part in ipairs(parts) do
        part:SetShown(shown)
    end
end

local function SetColorAll(parts, color)
    for _, part in ipairs(parts) do
        part:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
    end
end

local function AppendAll(list, parts)
    for _, part in ipairs(parts) do
        table.insert(list, part)
    end
end

-- Fläche mit abgerundeten Ecken (Viertelkreise aus der Portrait-Maske). Die Teile überlappen
-- nicht, damit auch halbtransparente Flächen gleichmäßig aussehen. Die Abstände left/top/right/bottom
-- zählen nach innen; negative Werte vergrößern die Fläche über den Rahmen hinaus.
local ROUND_CORNERS = {
    { "TOPLEFT", 1, -1, 0, 0.5, 0, 0.5 },
    { "TOPRIGHT", -1, -1, 0.5, 1, 0, 0.5 },
    { "BOTTOMLEFT", 1, 1, 0, 0.5, 0.5, 1 },
    { "BOTTOMRIGHT", -1, 1, 0.5, 1, 0.5, 1 },
}

local function CreateRounded(parent, layer, sublevel, radius, color, left, top, right, bottom)
    left, top, right, bottom = left or 0, top or 0, right or 0, bottom or 0
    local parts = {}

    local center = NewTexture(parent, layer, sublevel, color)
    center:SetPoint("TOPLEFT", parent, "TOPLEFT", left, -(top + radius))
    center:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -right, bottom + radius)
    table.insert(parts, center)

    local upper = NewTexture(parent, layer, sublevel, color)
    upper:SetPoint("TOPLEFT", parent, "TOPLEFT", left + radius, -top)
    upper:SetPoint("BOTTOMRIGHT", parent, "TOPRIGHT", -(right + radius), -(top + radius))
    table.insert(parts, upper)

    local lower = NewTexture(parent, layer, sublevel, color)
    lower:SetPoint("TOPLEFT", parent, "BOTTOMLEFT", left + radius, bottom + radius)
    lower:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -(right + radius), bottom)
    table.insert(parts, lower)

    for _, corner in ipairs(ROUND_CORNERS) do
        local texture = NewTexture(parent, layer, sublevel, color, CIRCLE)
        texture:SetSize(radius, radius)
        texture:SetTexCoord(corner[4], corner[5], corner[6], corner[7])
        texture:SetPoint(corner[1], parent, corner[1],
            corner[2] == 1 and left or -right,
            corner[3] == 1 and bottom or -top)
        table.insert(parts, texture)
    end
    return parts
end

local function Disc(parent, sublevel, color, x, y, diameter, list)
    local texture = NewTexture(parent, "ARTWORK", sublevel, color, CIRCLE)
    texture:SetSize(diameter, diameter)
    texture:SetPoint("CENTER", parent, "TOPLEFT", x, -y)
    table.insert(list, texture)
    return texture
end

local function Diamond(parent, sublevel, color, x, y, side, list)
    local texture = NewTexture(parent, "ARTWORK", sublevel, color)
    texture:SetSize(side, side)
    texture:SetRotation(DIAMOND_ROTATION)
    texture:SetPoint("CENTER", parent, "TOPLEFT", x, -y)
    table.insert(list, texture)
    return texture
end

local function Box(parent, sublevel, color, x, y, width, height, list)
    local texture = NewTexture(parent, "ARTWORK", sublevel, color)
    texture:SetSize(width, height)
    texture:SetPoint("CENTER", parent, "TOPLEFT", x, -y)
    table.insert(list, texture)
    return texture
end

-- Kartensymbole aus Kreisen und gedrehten Quadraten (die WoW-Schriften enthalten ♥♦♠♣ nicht
-- zuverlässig). size ist die Breite des Symbols, (x, y) seine Mitte.
-- Herz: ein auf die Spitze gestelltes Quadrat, auf dessen obere Kanten zwei Kreise sitzen.
local function DrawHeart(parent, sublevel, color, x, y, size, list, flipped)
    local side = size / (1 + SQRT2 / 2)
    local direction = flipped and -1 or 1
    local diamondY = y + direction * 0.0735 * side
    local lobeY = diamondY - direction * 0.3536 * side
    Diamond(parent, sublevel, color, x, diamondY, side, list)
    Disc(parent, sublevel, color, x - 0.3536 * side, lobeY, side, list)
    Disc(parent, sublevel, color, x + 0.3536 * side, lobeY, side, list)
    return side
end

-- Verschiebt die Ecken eines Rechtecks, um beliebige Vierecke (Rauten, Trapeze) zu zeichnen.
-- Ecken: 1 oben links, 2 unten links, 3 oben rechts, 4 unten rechts; y wächst hier nach oben.
local function Quad(parent, sublevel, color, x, y, width, height, offsets, list)
    local texture = Box(parent, sublevel, color, x, y, width, height, list)
    for vertex, offset in pairs(offsets) do
        texture:SetVertexOffset(vertex, offset[1], offset[2])
    end
    return texture
end

local HAS_VERTEX_OFFSET
do
    local probe = UIParent:CreateTexture()
    probe:Hide()
    HAS_VERTEX_OFFSET = probe.SetVertexOffset ~= nil
end

-- Karo: schlanke Raute
local function DrawRhombus(parent, sublevel, color, x, y, width, height, list)
    if not HAS_VERTEX_OFFSET then
        Diamond(parent, sublevel, color, x, y, width * 0.8, list)
        return
    end
    Quad(parent, sublevel, color, x, y, width, height, {
        [1] = { width / 2, 0 },
        [3] = { 0, -height / 2 },
        [4] = { -width / 2, 0 },
        [2] = { 0, height / 2 },
    }, list)
end

-- Stiel von Pik und Kreuz: Trapez, das sich nach unten verbreitert
local function DrawStem(parent, sublevel, color, x, top, bottom, width, list)
    local height = bottom - top
    if not HAS_VERTEX_OFFSET then
        Box(parent, sublevel, color, x, top + height / 2, width * 0.3, height, list)
        Box(parent, sublevel, color, x, bottom - height * 0.1, width, height * 0.2, list)
        return
    end
    local inset = width * 0.4
    Quad(parent, sublevel, color, x, top + height / 2, width, height, {
        [1] = { inset, 0 },
        [3] = { -inset, 0 },
    }, list)
end

local function DrawSuit(parent, suit, x, y, size, color, sublevel, list)
    if suit == 1 then
        DrawHeart(parent, sublevel, color, x, y, size, list, false)
    elseif suit == 2 then
        DrawRhombus(parent, sublevel, color, x, y, size * 0.8, size * 1.08, list)
    elseif suit == 3 then
        -- Pik: umgedrehtes Herz mit Stiel, etwas nach oben versetzt
        local side = size / (1 + SQRT2 / 2)
        local bodyY = y - 0.18 * side
        DrawHeart(parent, sublevel, color, x, bodyY, size, list, true)
        DrawStem(parent, sublevel, color, x, bodyY + 0.2 * side, bodyY + 1.22 * side, 0.72 * side, list)
    else
        -- Kreuz: drei überlappende Kreise mit Füllung in der Mitte und Stiel
        local diameter = size * 0.52
        Disc(parent, sublevel, color, x, y - 0.25 * size, diameter, list)
        Disc(parent, sublevel, color, x - 0.24 * size, y + 0.08 * size, diameter, list)
        Disc(parent, sublevel, color, x + 0.24 * size, y + 0.08 * size, diameter, list)
        Disc(parent, sublevel, color, x, y - 0.02 * size, diameter * 0.6, list)
        DrawStem(parent, sublevel, color, x, y + 0.02 * size, y + 0.55 * size, size * 0.42, list)
    end
end

-- 1-Pixel-Rahmen aus vier Texturen, nach innen versetzt
local function CreateFrameLines(parent, layer, sublevel, color, inset, list)
    local function Edge(pointA, ax, ay, pointB, bx, by, horizontal)
        local edge = NewTexture(parent, layer, sublevel, color)
        edge:SetPoint(pointA, parent, pointA, ax * inset, ay * inset)
        edge:SetPoint(pointB, parent, pointB, bx * inset, by * inset)
        if horizontal then
            edge:SetHeight(1)
        else
            edge:SetWidth(1)
        end
        table.insert(list, edge)
    end
    Edge("TOPLEFT", 1, -1, "TOPRIGHT", -1, -1, true)
    Edge("BOTTOMLEFT", 1, 1, "BOTTOMRIGHT", -1, 1, true)
    Edge("TOPLEFT", 1, -1, "BOTTOMLEFT", 1, 1, false)
    Edge("TOPRIGHT", -1, -1, "BOTTOMRIGHT", -1, 1, false)
end

local function SetVerticalGradient(texture, bottom, top, bottomAlpha, topAlpha)
    texture:SetColorTexture(1, 1, 1, 1)
    texture:SetGradient("VERTICAL",
        CreateColor(bottom[1], bottom[2], bottom[3], bottomAlpha or 1),
        CreateColor(top[1], top[2], top[3], topAlpha or bottomAlpha or 1))
end

-- ---------------------------------------------------------------------------
-- Hervorhebungen und Kartenansicht
-- ---------------------------------------------------------------------------

local function SetHighlight(kind, parts, color)
    local current = highlights[kind]
    if current == parts then
        return
    end
    if current then
        SetShownAll(current, false)
    end
    highlights[kind] = parts
    if parts then
        SetColorAll(parts, color)
        SetShownAll(parts, true)
    end
end

local function ClearHighlights()
    SetHighlight("hover", nil)
    SetHighlight("target", nil)
end

local function ShowFace(view, faceUp)
    if view.faceShown == faceUp then
        return
    end
    view.faceShown = faceUp
    SetShownAll(view.faceParts, faceUp)
    SetShownAll(view.backParts, not faceUp)
end

local function SetLifted(view, lifted)
    SetShownAll(view.shadow, not lifted)
    SetShownAll(view.liftShadow, lifted)
end

local function ApplyPosition(card)
    card.view:SetPoint("TOPLEFT", field, "TOPLEFT", card.dx, -card.dy)
end

local function ApplyLevel(card, level)
    if card.appliedLevel ~= level then
        card.appliedLevel = level
        card.view:SetFrameLevel(level)
    end
end

-- Setzt nur das Ziel; die Karte gleitet in AnimateCards dorthin.
local function PlaceCard(card, x, y, level)
    card.x, card.y, card.level = x, y, level
    ShowFace(card.view, card.faceUp and not card.revealPending)
end

local function AnimateCards(elapsed)
    if not started then
        return
    end
    local smoothing = 1 - math.exp(-elapsed * ANIM_SPEED)
    local stillDealing = false
    for _, card in ipairs(cards) do
        if card.delay > 0 then
            card.delay = card.delay - elapsed
        elseif not card.dragging then
            local deltaX, deltaY = card.x - card.dx, card.y - card.dy
            local distance = math.sqrt(deltaX * deltaX + deltaY * deltaY)
            local step = math.max(distance * smoothing, ANIM_MIN_SPEED * elapsed)
            if distance > 0 and step < distance then
                card.dx = card.dx + deltaX * step / distance
                card.dy = card.dy + deltaY * step / distance
                ApplyPosition(card)
                ApplyLevel(card, card.level + FLY_LEVEL_BONUS)
            elseif distance > 0 or card.appliedLevel ~= card.level or card.revealPending then
                card.dx, card.dy = card.x, card.y
                ApplyPosition(card)
                ApplyLevel(card, card.level)
                if card.revealPending then
                    card.revealPending = false
                    ShowFace(card.view, card.faceUp)
                end
            end
        end
        if card.delay > 0 or card.revealPending then
            stillDealing = true
        end
    end
    dealing = stillDealing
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
    SetHighlight("hover", nil)
    local baseLevel = field:GetFrameLevel() + 5

    for index, card in ipairs(stock.cards) do
        PlaceCard(card, ColumnX(1), TOP_Y, baseLevel + index)
    end
    stockRing:SetShown(#stock.cards == 0 and #waste.cards > 0)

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
    scoreValue:SetText(FormatNumber(score))
    recordValue:SetText(FormatNumber(math.max(GetHighscore(), score)))
end

local function ShowOverlay(title, text, buttonText, onClick)
    pendingOverlay = nil
    overlayTitle:SetText(title)
    overlayText:SetText(text)
    overlayButton:SetText(buttonText)
    overlayButton:SetScript("OnClick", onClick)
    overlayPanel:SetHeight(20 + overlayTitle:GetStringHeight() + 12 + overlayText:GetStringHeight() + 18 + 24 + 18)
    overlay:Show()
end

-- ---------------------------------------------------------------------------
-- Maus
-- ---------------------------------------------------------------------------

local function CanInteract()
    return state == "running" and not autoFinishing and not dealing and not drag
end

-- Ziel ist die Spalte unter der Mitte der gezogenen Karte.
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

local function GetDragTarget()
    local x, y = GetCursorInField()
    local centerX = x - drag.offsetX + CARD_WIDTH / 2
    local centerY = y - drag.offsetY + CARD_HEIGHT / 2
    local target = FindDropTarget(centerX, centerY)
    if target and IsMoveValid(drag.pile, drag.index, target) then
        return target
    end
end

local function HighlightPile(pile)
    if not pile then
        SetHighlight("target", nil)
        return
    end
    local top = TopCard(pile)
    SetHighlight("target", top and top.view.glow or pile.glow, TARGET_GLOW)
end

local function OnCardEnter(card)
    if not CanInteract() then
        return
    end
    local pile = card.pile
    if (pile.kind == "stock" and card == TopCard(pile)) or CanPickUp(pile, IndexOf(card)) then
        SetHighlight("hover", card.view.glow, HOVER_GLOW)
    end
end

local function OnCardLeave(card)
    if highlights.hover == card.view.glow then
        SetHighlight("hover", nil)
    end
end

local function OnCardMouseDown(card, button)
    if not CanInteract() then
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

    local run = {}
    for runIndex = index, #pile.cards do
        table.insert(run, pile.cards[runIndex])
    end
    local x, y = GetCursorInField()
    drag = {
        pile = pile,
        index = index,
        cards = run,
        startX = x,
        startY = y,
        offsetX = x - card.dx,
        offsetY = y - card.dy,
        moved = false,
    }
end

local function EndDrag()
    local current = drag
    drag = nil
    SetHighlight("target", nil)
    if current then
        for _, card in ipairs(current.cards) do
            card.dragging = false
            SetLifted(card.view, false)
        end
    end
    return current
end

local function OnCardMouseUp(button)
    if not drag or button ~= "LeftButton" then
        return
    end
    local wasMoved = drag.moved
    local target = wasMoved and GetDragTarget()
    local current = EndDrag()

    if wasMoved then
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
        SetHighlight("hover", nil)
        for _, card in ipairs(drag.cards) do
            card.dragging = true
            SetLifted(card.view, true)
        end
    end

    local level = field:GetFrameLevel() + DRAG_LEVEL_BONUS
    for offset, card in ipairs(drag.cards) do
        card.dx = x - drag.offsetX
        card.dy = y - drag.offsetY + (offset - 1) * UP_OFFSET
        ApplyPosition(card)
        ApplyLevel(card, level + offset)
    end
    HighlightPile(GetDragTarget())
end

local function CancelDrag()
    if drag then
        EndDrag()
        Layout()
    end
end

-- ---------------------------------------------------------------------------
-- Aufbau
-- ---------------------------------------------------------------------------

local function CreateCardFace(view, suit, rank, color, parts)
    AppendAll(parts, CreateRounded(view, "BORDER", 1, CARD_RADIUS - 1, FACE_COLOR, 1, 1, 1, 1))

    -- Eckzeichen: oben Wert links und Farbe rechts (bleiben in überlappenden Reihen sichtbar),
    -- unten gespiegelt.
    local topRank = CreateText(view, 13, nil, CARD_FONT)
    topRank:SetPoint("TOPLEFT", view, "TOPLEFT", 3, -2)
    topRank:SetTextColor(color[1], color[2], color[3])
    topRank:SetText(RANK_NAMES[rank])
    table.insert(parts, topRank)

    local bottomRank = CreateText(view, 13, nil, CARD_FONT)
    bottomRank:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -3, 2)
    bottomRank:SetTextColor(color[1], color[2], color[3])
    bottomRank:SetText(RANK_NAMES[rank])
    table.insert(parts, bottomRank)

    DrawSuit(view, suit, CARD_WIDTH - 8.5, 9, 9, color, 3, parts)
    DrawSuit(view, suit, 8.5, CARD_HEIGHT - 9, 9, color, 3, parts)

    local centerX, centerY = CARD_WIDTH / 2, CARD_HEIGHT / 2
    if rank >= 11 then
        -- Bildkarten: dezent getöntes, abgerundetes Feld mit großem Buchstaben und Symbol
        AppendAll(parts, CreateRounded(view, "ARTWORK", 0, 3, { color[1], color[2], color[3], 0.08 }, 8, 16, 8, 16))

        local letter = CreateText(view, 19, nil, CARD_FONT)
        letter:SetPoint("CENTER", view, "TOPLEFT", centerX, -(centerY - 4))
        letter:SetTextColor(color[1], color[2], color[3])
        letter:SetText(RANK_NAMES[rank])
        table.insert(parts, letter)

        DrawSuit(view, suit, centerX, centerY + 9, 8, color, 3, parts)
    elseif rank == 1 then
        DrawSuit(view, suit, centerX, centerY, 22, color, 3, parts)
    else
        DrawSuit(view, suit, centerX, centerY, 17, color, 3, parts)
    end
end

local function CreateCardBack(view, parts)
    AppendAll(parts, CreateRounded(view, "BORDER", 1, CARD_RADIUS - 1, BACK_COLOR, 1, 1, 1, 1))

    local panel = view:CreateTexture(nil, "ARTWORK", nil, 0)
    panel:SetPoint("TOPLEFT", view, "TOPLEFT", 4, -4)
    panel:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -4, 4)
    SetVerticalGradient(panel, BACK_DARK, BACK_LIGHT)
    table.insert(parts, panel)

    CreateFrameLines(view, "ARTWORK", 1, { GOLD[1], GOLD[2], GOLD[3], 0.85 }, 3, parts)
    CreateFrameLines(view, "ARTWORK", 1, { GOLD[1], GOLD[2], GOLD[3], 0.3 }, 6, parts)

    -- Emblem: verschachtelte Rauten mit vier kleinen Rauten drumherum
    local centerX, centerY = CARD_WIDTH / 2, CARD_HEIGHT / 2
    Diamond(view, 2, GOLD, centerX, centerY, 13, parts)
    Diamond(view, 3, BACK_COLOR, centerX, centerY, 9, parts)
    Diamond(view, 4, GOLD, centerX, centerY, 4, parts)
    local dotColor = { GOLD[1], GOLD[2], GOLD[3], 0.7 }
    Diamond(view, 2, dotColor, centerX, centerY - 17, 3, parts)
    Diamond(view, 2, dotColor, centerX, centerY + 17, 3, parts)
    Diamond(view, 2, dotColor, centerX - 11, centerY, 3, parts)
    Diamond(view, 2, dotColor, centerX + 11, centerY, 3, parts)
end

local function CreateCard(suit, rank)
    local card = {
        suit = suit, rank = rank, faceUp = false,
        x = 0, y = 0, dx = 0, dy = 0, level = 0, delay = 0,
    }
    local color = suit <= 2 and RED or BLACK

    local view = CreateFrame("Frame", nil, field)
    view:SetSize(CARD_WIDTH, CARD_HEIGHT)
    view:EnableMouse(true)

    view.glow = CreateRounded(view, "BACKGROUND", -8, CARD_RADIUS + 2, TARGET_GLOW, -2, -2, -2, -2)
    SetShownAll(view.glow, false)
    view.shadow = CreateRounded(view, "BACKGROUND", -6, CARD_RADIUS, { 0, 0, 0, 0.3 }, 1, 2, -1, -2)
    view.liftShadow = CreateRounded(view, "BACKGROUND", -7, CARD_RADIUS + 1, { 0, 0, 0, 0.35 }, 2, 4, -4, -6)
    SetShownAll(view.liftShadow, false)
    CreateRounded(view, "BORDER", 0, CARD_RADIUS, CARD_EDGE)

    view.faceParts = {}
    view.backParts = {}
    CreateCardFace(view, suit, rank, color, view.faceParts)
    CreateCardBack(view, view.backParts)
    ShowFace(view, false)

    view:SetScript("OnMouseDown", function(_, button)
        OnCardMouseDown(card, button)
    end)
    view:SetScript("OnMouseUp", function(_, button)
        OnCardMouseUp(button)
    end)
    view:SetScript("OnEnter", function()
        OnCardEnter(card)
    end)
    view:SetScript("OnLeave", function()
        OnCardLeave(card)
    end)

    card.view = view
    return card
end

local function CreateSlot(x, y, label)
    local slot = CreateFrame("Frame", nil, field)
    slot:SetSize(CARD_WIDTH, CARD_HEIGHT)
    slot:SetPoint("TOPLEFT", field, "TOPLEFT", x, -y)

    slot.glow = CreateRounded(slot, "BACKGROUND", 0, CARD_RADIUS + 2, TARGET_GLOW, -2, -2, -2, -2)
    SetShownAll(slot.glow, false)
    CreateRounded(slot, "BACKGROUND", 1, CARD_RADIUS, { 1, 1, 1, 0.2 })
    CreateRounded(slot, "BACKGROUND", 2, CARD_RADIUS - 1, { 0, 0, 0, 0.38 }, 1, 1, 1, 1)

    if label then
        local text = CreateText(slot, 18)
        text:SetPoint("CENTER")
        text:SetTextColor(1, 1, 1, 0.16)
        text:SetText(label)
    end
    return slot
end

local function CreatePile(kind)
    local pile = { kind = kind, cards = {} }
    table.insert(allPiles, pile)
    return pile
end

local function CreateFelt()
    local felt = field:CreateTexture(nil, "BACKGROUND", nil, -8)
    felt:SetAllPoints()
    SetVerticalGradient(felt, FELT_DARK, FELT_LIGHT)

    -- weiches Licht von oben auf den Tisch (bleibt innerhalb des Spielfelds)
    local light = field:CreateTexture(nil, "BACKGROUND", nil, -7)
    light:SetPoint("TOPLEFT")
    light:SetPoint("TOPRIGHT")
    light:SetHeight(FIELD_HEIGHT * 0.6)
    SetVerticalGradient(light, { 1, 1, 0.85 }, { 1, 1, 0.85 }, 0, 0.07)

    -- dunkle Ränder
    local vignette = 34
    local edges = {
        { "TOPLEFT", "TOPRIGHT", "VERTICAL", false },
        { "BOTTOMLEFT", "BOTTOMRIGHT", "VERTICAL", true },
        { "TOPLEFT", "BOTTOMLEFT", "HORIZONTAL", true },
        { "TOPRIGHT", "BOTTOMRIGHT", "HORIZONTAL", false },
    }
    for _, edge in ipairs(edges) do
        local texture = field:CreateTexture(nil, "BACKGROUND", nil, -6)
        texture:SetPoint(edge[1])
        texture:SetPoint(edge[2])
        if edge[3] == "VERTICAL" then
            texture:SetHeight(vignette)
        else
            texture:SetWidth(vignette)
        end
        texture:SetColorTexture(1, 1, 1, 1)
        -- VERTICAL: erste Farbe unten, HORIZONTAL: erste Farbe links
        local dark, clear = CreateColor(0, 0, 0, 0.4), CreateColor(0, 0, 0, 0)
        if edge[4] then
            texture:SetGradient(edge[3], dark, clear)
        else
            texture:SetGradient(edge[3], clear, dark)
        end
    end

    local hairlines = {}
    CreateFrameLines(field, "BACKGROUND", -5, { GOLD[1], GOLD[2], GOLD[3], 0.3 }, 0, hairlines)
end

local function CreateStat(hud, x, label, valueColor)
    local labelText = CreateText(hud, 9)
    labelText:SetPoint("LEFT", hud, "LEFT", x, 0)
    labelText:SetTextColor(LABEL_COLOR[1], LABEL_COLOR[2], LABEL_COLOR[3])
    labelText:SetText(label)

    local value = CreateText(hud, 12, "OUTLINE")
    value:SetPoint("LEFT", labelText, "RIGHT", 5, 0)
    if valueColor then
        value:SetTextColor(valueColor[1], valueColor[2], valueColor[3])
    end
    return value
end

local function CreateHud()
    local hud = CreateFrame("Frame", nil, field)
    hud:SetPoint("BOTTOMLEFT", field, "BOTTOMLEFT", 0, 0)
    hud:SetPoint("BOTTOMRIGHT", field, "BOTTOMRIGHT", 0, 0)
    hud:SetHeight(HUD_HEIGHT)
    hud:SetFrameLevel(field:GetFrameLevel() + 2)

    local background = hud:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    SetVerticalGradient(background, { 0, 0, 0 }, { 0, 0, 0 }, 0.7, 0.45)

    local line = NewTexture(hud, "BORDER", 0, { GOLD[1], GOLD[2], GOLD[3], 0.35 })
    line:SetPoint("TOPLEFT")
    line:SetPoint("TOPRIGHT")
    line:SetHeight(1)

    scoreValue = CreateStat(hud, 9, "PUNKTE")
    timeValue = CreateStat(hud, 110, "ZEIT")
    recordValue = CreateStat(hud, 178, "REKORD", GOLD)

    local newGameButton = CreateFrame("Button", nil, hud, "UIPanelButtonTemplate")
    newGameButton:SetSize(56, 20)
    newGameButton:SetPoint("RIGHT", hud, "RIGHT", -4, 0)
    newGameButton:SetText("Neu")
    newGameButton:SetScript("OnClick", function()
        Solitaire.Start(mode)
    end)
end

local function CreateOverlay(border)
    overlay = CreateFrame("Frame", nil, border)
    overlay:SetAllPoints(field)
    overlay:SetFrameLevel(field:GetFrameLevel() + 400)
    overlay:EnableMouse(true)   -- verhindert Klicks auf die Karten darunter
    local dim = overlay:CreateTexture(nil, "BACKGROUND")
    dim:SetAllPoints()
    dim:SetColorTexture(0, 0.02, 0.01, 0.6)

    overlayPanel = CreateFrame("Frame", nil, overlay, "BackdropTemplate")
    overlayPanel:SetSize(250, 150)
    overlayPanel:SetPoint("CENTER", overlay, "CENTER", 0, 10)
    overlayPanel:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    overlayPanel:SetBackdropColor(0.05, 0.06, 0.1, 0.95)
    overlayPanel:SetBackdropBorderColor(FRAME_BLUE[1], FRAME_BLUE[2], FRAME_BLUE[3], 1)

    local accent = overlayPanel:CreateTexture(nil, "ARTWORK")
    accent:SetPoint("TOPLEFT", overlayPanel, "TOPLEFT", 1, -1)
    accent:SetPoint("TOPRIGHT", overlayPanel, "TOPRIGHT", -1, -1)
    accent:SetHeight(3)
    accent:SetColorTexture(1, 1, 1, 1)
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
    overlayButton:SetPoint("BOTTOM", overlayPanel, "BOTTOM", 0, 18)
    overlay:Hide()
end

local function CreateTable()
    local border = CreateFrame("Frame", nil, root, "BackdropTemplate")
    border:SetSize(FIELD_WIDTH + FIELD_BORDER * 2, FIELD_HEIGHT + FIELD_BORDER * 2)
    border:SetPoint("TOP", root, "TOP", 0, -10)
    border:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = FIELD_BORDER })
    border:SetBackdropColor(FELT_DARK[1], FELT_DARK[2], FELT_DARK[3], 1)
    border:SetBackdropBorderColor(FRAME_BLUE[1], FRAME_BLUE[2], FRAME_BLUE[3], 1)

    field = CreateFrame("Frame", nil, border)
    field:SetSize(FIELD_WIDTH, FIELD_HEIGHT)
    field:SetPoint("CENTER")
    CreateFelt()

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
        if CanInteract() and #stock.cards == 0 then
            DrawFromStock()
            Layout()
            UpdateHud()
        end
    end)
    stockRing = CreateFrame("Frame", nil, stockSlot)
    stockRing:SetAllPoints()
    local ringParts = {}
    Disc(stockRing, 0, { 1, 1, 1, 0.45 }, CARD_WIDTH / 2, 25, 22, ringParts)
    Disc(stockRing, 1, { 0.03, 0.22, 0.12, 1 }, CARD_WIDTH / 2, 25, 17, ringParts)
    Diamond(stockRing, 2, { 1, 1, 1, 0.45 }, CARD_WIDTH / 2, 25, 5, ringParts)
    stockLabel = CreateText(stockRing, 9)
    stockLabel:SetPoint("BOTTOM", stockRing, "BOTTOM", 0, 6)
    stockLabel:SetTextColor(1, 1, 1, 0.6)
    stockLabel:SetText("Wenden")
    stockRing:Hide()

    CreateSlot(ColumnX(2), TOP_Y)
    for index = 1, 4 do
        foundations[index].glow = CreateSlot(ColumnX(3 + index), TOP_Y, "A").glow
    end
    for column = 1, 7 do
        tableau[column].glow = CreateSlot(ColumnX(column), TABLEAU_Y, "K").glow
    end

    for suit = 1, 4 do
        for rank = 1, 13 do
            table.insert(cards, CreateCard(suit, rank))
        end
    end

    CreateHud()
    CreateOverlay(border)
end

function Solitaire.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    CreateTable()

    root:SetScript("OnHide", CancelDrag)
    root:SetScript("OnUpdate", function(_, elapsed)
        AnimateCards(elapsed)

        if pendingOverlay then
            pendingOverlay.delay = pendingOverlay.delay - elapsed
            if pendingOverlay.delay <= 0 then
                local spec = pendingOverlay
                ShowOverlay(spec.title, spec.text, spec.buttonText, spec.onClick)
            end
        end

        if state ~= "running" or dealing then
            return
        end

        seconds = seconds + elapsed
        local second = math.floor(seconds)
        if second ~= shownSecond then
            shownSecond = second
            timeValue:SetText(FormatTime(second))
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
        EndDrag()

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
        -- Erst einblenden, wenn die letzte Karte gelandet ist.
        pendingOverlay = {
            delay = WIN_OVERLAY_DELAY,
            title = "GEWONNEN!",
            text = text,
            buttonText = "Neues Spiel",
            onClick = function()
                Solitaire.Start(mode)
            end,
        }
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
    EndDrag()
    ClearHighlights()
    autoFinishing = false
    resultSaved = false
    pendingOverlay = nil
    for _, pile in ipairs(allPiles) do
        pile.cards = {}
    end

    local deck = {}
    for index, card in ipairs(cards) do
        card.faceUp = false
        card.revealPending = false
        card.delay = 0
        -- alle Karten starten auf dem Nachziehstapel und werden von dort ausgeteilt
        card.dx, card.dy = ColumnX(1), TOP_Y
        ApplyPosition(card)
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
            card.revealPending = card.faceUp
            table.insert(tableau[column].cards, card)
        end
    end
    for index = #deck, nextCard, -1 do
        local card = deck[index]
        card.pile = stock
        table.insert(stock.cards, card)
    end

    -- Austeilen wie am echten Tisch: reihenweise von links nach rechts.
    local order = 0
    for row = 1, 7 do
        for column = row, 7 do
            tableau[column].cards[row].delay = DEAL_START_DELAY + order * DEAL_STEP
            order = order + 1
        end
    end

    state = "running"
    started = true
    dealing = true
    overlay:Hide()
    Sounds.Play("shuffle")
    timeValue:SetText(FormatTime(0))
    Layout()
    UpdateHud()
end

function Solitaire.Pause()
    if state ~= "running" then
        return
    end
    CancelDrag()
    ClearHighlights()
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
    EndDrag()
    autoFinishing = false
    pendingOverlay = nil
    if overlay then
        ClearHighlights()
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
