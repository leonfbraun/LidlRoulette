local addonName, addonTable = ...

-- Guitar Hero im Flugzeug: Vor jeder Runde wird ein Song gewählt, jeder Song hat seine eigene
-- Bestenliste (Modus der Bestenliste = Song-ID). Wertung wie bei der WoW-Hero-Challenge
-- (GuitarHeroSimple.lua), Darstellung und Steuerung passen ins kleine Flugfenster.
-- Gewertet werden nur zu Ende gespielte Songs: Musik lässt sich in WoW nicht anhalten, daher
-- stoppt "Pause" (auch das Minimieren des Fensters) den Song.
local GuitarHero = {}
addonTable.FlightGuitarHero = GuitarHero

local GAME_ID = "guitarhero"

-- Ablauf
local COUNTDOWN_SECONDS = 3
local MUSIC_FADE_SECONDS = 0.8

-- Wertung (wie in GuitarHeroSimple.lua)
local HIT_WINDOW = 0.24         -- bis hierhin zählt ein Tastendruck als Treffer (± Sekunden)
local WRONG_KEY_WINDOW = 0.12   -- falsche Taste kostet die Note nur, wenn sie so nah dran liegt
local PERFECT_WINDOW = 0.05
local GOOD_WINDOW = 0.1
local MULTIPLIER_STEPS = {      -- absteigend sortiert
    { combo = 50, multiplier = 4 },
    { combo = 25, multiplier = 3 },
    { combo = 10, multiplier = 2 },
}
local RANKS = {                 -- absteigend sortiert, Anteil gewichteter Treffer
    { rank = "S", accuracy = 0.95, color = { 1, 0.84, 0.25 } },
    { rank = "A", accuracy = 0.85, color = { 0.35, 1, 0.5 } },
    { rank = "B", accuracy = 0.7, color = { 0.35, 0.75, 1 } },
    { rank = "C", accuracy = 0.55, color = { 1, 0.65, 0.25 } },
    { rank = "D", accuracy = 0, color = { 1, 0.3, 0.3 } },
}
local JUDGEMENTS = {
    perfect = { text = "PERFEKT", weight = 1, points = 100, color = { 0.45, 1, 0.55 } },
    good = { text = "GUT", weight = 0.75, points = 100, color = { 1, 0.9, 0.3 } },
    ok = { text = "OK", weight = 0.5, points = 95, color = { 1, 0.62, 0.25 } },
}
local MISS_COLOR = { 1, 0.28, 0.28 }
local RELEASED_COLOR = { 1, 0.55, 0.25 }
local HOLD_POINTS_PER_BEAT = 50 -- vor dem Multiplikator, der beim Anschlagen galt
local HOLD_RELEASE_TOLERANCE = 0.12 -- so früh vor dem Ende darf losgelassen werden

-- Spielfeld
local LANE_KEYS = { "A", "W", "S", "D" }
local LANE_COLORS = {
    A = { 0.25, 0.85, 0.42 },
    W = { 0.95, 0.78, 0.22 },
    S = { 0.9, 0.3, 0.28 },
    D = { 0.25, 0.62, 0.95 },
}
-- Pfeiltasten spielen dieselben Spuren
local KEY_LANES = { A = "A", W = "W", S = "S", D = "D", LEFT = "A", UP = "W", DOWN = "S", RIGHT = "D" }
local HYPE_COLORS = {
    { 0.55, 0.6, 0.7 },
    { 0.3, 0.8, 1 },
    { 0.85, 0.4, 1 },
    { 1, 0.78, 0.2 },
}
local DIFFICULTIES = {
    easy = { label = "LEICHT", color = "59ff7a" },
    medium = { label = "MITTEL", color = "ffdf4a" },
    hard = { label = "SCHWER", color = "ff5c5c" },
    extreme = { label = "EXTREM", color = "c85cff" },
}

local HUD_TOP = 6
local HUD_WIDTH = 340
local LANE_WIDTH = 62
local HIGHWAY_WIDTH = LANE_WIDTH * #LANE_KEYS
local HIGHWAY_HEIGHT = 394
local HIGHWAY_TOP = 54
local SIDE_WIDTH = (372 - HIGHWAY_WIDTH) / 2
local HIT_Y = 40
local NOTE_SIZE = 38
local PAD_SIZE = 46
local TAIL_WIDTH = 14
local NOTE_TRAVEL_SECONDS = 1.2
local NOTE_START_Y = HIGHWAY_HEIGHT + NOTE_SIZE / 2
local NOTE_SPEED = (NOTE_START_Y - HIT_Y) / NOTE_TRAVEL_SECONDS
local NOTE_TAIL_SECONDS = HIT_WINDOW + 0.12 -- so lange fällt eine verpasste Note noch sichtbar weiter
local BEAT_LINE_COUNT = 8       -- reicht bis 300 BPM
local FLASH_SECONDS = 0.22
local POPUP_SECONDS = 0.6
local MISS_FLASH_SECONDS = 0.3

-- Songauswahl
local LIST_WIDTH = 344
local LIST_TOP = 36
local LIST_HEIGHT = 226
local ROW_HEIGHT = 34
local ROW_SPACING = 3
local DETAIL_ROWS = 5
local DETAIL_ROW_HEIGHT = 16

local WHITE = "Interface\\Buttons\\WHITE8X8"
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local FONT = "Fonts\\FRIZQT__.TTF"
local ACCENT = { 0.95, 0.35, 0.6 }
local Sounds = addonTable.FlightSounds
local PREFIX = "|cff2674cc[L|cffff0000i|rDL Roulette]|r "

-- Darstellung
local root
local selectPanel
local songRows = {}
local songList
local listThumb
local listScroll = 0
local detailTitle
local detailInfo
local detailRows = {}
local detailEmpty
local playButton
local gamePanel
local highway
local noteLayer
local songText
local timeText
local scoreText
local recordText
local progressBar
local multiplierText
local comboText
local accuracyText
local judgementText
local judgementSubText
local countdownText
local hintText
local missFlash
local laneViews = {}
local beatLines = {}
local markerPool = {}
local activeMarkers = {}
local overlay
local overlayTitle
local overlaySong
local overlayScore
local overlayStats
local overlayBadges
local retryButton
local backButton

-- Zustand
local state = "idle"            -- idle | select | running | stopped | over
local songs
local songsById = {}
local selectedId
local current
local notes = {}
local holdCount = 0
local nextToSpawn = 1
local nextToExpire = 1
local beatDuration = 0.5
local startedAt = 0
local musicStarted = false
local songSoundHandle
local counts = {}
local score = 0
local combo = 0
local bestCombo = 0
local multiplier = 1
local judgedWeight = 0
local judgedNotes = 0
local holdsCompleted = 0
local previousBest = 0
local lastCountdown
local lastSecond
local hudDirty = false
local popupAt
local missFlashAt
local heldKeys = {}
local keyboardEnabled = false

local musicFadeTicker
local musicVolumeBeforeGame
local musicVolumeRestoring

-- ---------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function FormatNumber(value)
    local text = tostring(math.floor(value))
    local formatted = text:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (formatted:gsub("^%.", ""))
end

local function FormatTime(seconds)
    seconds = math.max(0, math.ceil(seconds))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function DifficultyLabel(difficulty)
    local info = DIFFICULTIES[difficulty]
    if not info then
        return string.upper(tostring(difficulty or "?"))
    end
    return "|cff" .. info.color .. info.label .. "|r"
end

local function GetMultiplier(comboLength)
    for _, step in ipairs(MULTIPLIER_STEPS) do
        if comboLength >= step.combo then
            return step.multiplier
        end
    end
    return 1
end

local function GetRank(accuracy)
    for _, candidate in ipairs(RANKS) do
        if accuracy >= candidate.accuracy then
            return candidate
        end
    end
    return RANKS[#RANKS]
end

local function GetOwnRank(songId)
    for rank, entry in ipairs(addonTable.Leaderboard.GetEntries(GAME_ID, songId)) do
        if entry.isMe then
            return rank
        end
    end
end

-- ---------------------------------------------------------------------------
-- Songs
-- ---------------------------------------------------------------------------

-- Die Song-ID ist zugleich der Modus der Bestenliste und muss daher alphanumerisch sein.
-- Ohne eigenes "id"-Feld wird der Dateiname der Musik verwendet.
local function GetSongId(song)
    if type(song.music) ~= "string" then
        return nil
    end
    local id = song.id or song.music:match("([%w]+)%.[Oo][Gg][Gg]$")
    if type(id) == "string" and id:match("^%w+$") then
        return id
    end
end

local function IsValidSong(song)
    return type(song.title) == "string" and song.title ~= ""
        and type(song.music) == "string" and song.music ~= ""
        and type(song.bpm) == "number" and song.bpm >= 30 and song.bpm <= 300
        and type(song.duration) == "number" and song.duration > 0 and song.duration <= 600
        and type(song.beatOffset) == "number" and song.beatOffset >= 0 and song.beatOffset < song.duration
        and type(song.stepsPerBeat) == "number" and song.stepsPerBeat >= 1 and song.stepsPerBeat <= 8
        and song.stepsPerBeat == math.floor(song.stepsPerBeat)
        and type(song.chart) == "string"
end

-- "=" ist nur direkt hinter einer Note oder einem weiteren "=" gültig.
local function NormalizeChart(chart)
    local normalized = chart:gsub("%s", ""):upper()
    if normalized:match("^[WASD%-=]+$") and normalized:match("[WASD]")
        and not normalized:match("^=") and not normalized:match("%-=") then
        return normalized
    end
end

local function LoadSongs()
    if songs then
        return songs
    end
    songs = {}
    for _, song in ipairs(addonTable.GuitarHeroSongs or {}) do
        if type(song) == "table" and IsValidSong(song) then
            local id = GetSongId(song)
            local chart = NormalizeChart(song.chart)
            if id and chart and not songsById[id] then
                local entry = { id = id, song = song, chart = chart }
                table.insert(songs, entry)
                songsById[id] = entry
            end
        end
    end
    return songs
end

-- Halte-Noten: Jedes "=" hinter einer Note verlängert das Halten um einen Schritt.
local function BuildNotes(entry)
    local song = entry.song
    local beatSeconds = 60 / song.bpm
    local stepSeconds = beatSeconds / song.stepsPerBeat
    local stepCount = math.min(#entry.chart, math.floor((song.duration - song.beatOffset) / stepSeconds) + 1)
    local list = {}
    local holds = 0
    local holdNote
    for step = 0, stepCount - 1 do
        local symbol = entry.chart:sub(step + 1, step + 1)
        local stepTime = song.beatOffset + step * stepSeconds
        if symbol == "=" then
            if holdNote then
                if not holdNote.endT then
                    holds = holds + 1
                end
                holdNote.endT = stepTime
                holdNote.holdPoints = math.floor(HOLD_POINTS_PER_BEAT * (stepTime - holdNote.t) / beatSeconds + 0.5)
            end
        elseif symbol == "-" then
            holdNote = nil
        else
            holdNote = { key = symbol, t = stepTime }
            table.insert(list, holdNote)
        end
    end
    return list, holds
end

-- ---------------------------------------------------------------------------
-- Hintergrundmusik (wie bei der WoW-Hero-Challenge)
-- ---------------------------------------------------------------------------

local function FadeBackgroundMusic(targetVolume, onFinished)
    if musicFadeTicker then
        musicFadeTicker:Cancel()
        musicFadeTicker = nil
    end

    local startVolume = tonumber(GetCVar("Sound_MusicVolume"))
    if startVolume == nil then
        if onFinished then
            onFinished()
        end
        return
    end

    local fadeStartedAt = GetTime()
    musicFadeTicker = C_Timer.NewTicker(0.05, function()
        local progress = math.min((GetTime() - fadeStartedAt) / MUSIC_FADE_SECONDS, 1)
        SetCVar("Sound_MusicVolume", string.format("%.3f", startVolume + (targetVolume - startVolume) * progress))
        if progress >= 1 then
            musicFadeTicker:Cancel()
            musicFadeTicker = nil
            if onFinished then
                onFinished()
            end
        end
    end)
end

local function MuteBackgroundMusic()
    -- Läuft das Einblenden der letzten Runde noch, ist der aktuelle CVar nur ein Zwischenwert.
    musicVolumeBeforeGame = musicVolumeRestoring or tonumber(GetCVar("Sound_MusicVolume"))
    musicVolumeRestoring = nil
    if musicVolumeBeforeGame ~= nil and musicVolumeBeforeGame > 0 then
        FadeBackgroundMusic(0)
    end
end

local function RestoreBackgroundMusic()
    if musicVolumeBeforeGame == nil then
        return
    end
    musicVolumeRestoring = musicVolumeBeforeGame
    musicVolumeBeforeGame = nil
    FadeBackgroundMusic(musicVolumeRestoring, function()
        musicVolumeRestoring = nil
    end)
end

local function StopMusic()
    if songSoundHandle then
        StopSound(songSoundHandle)
        songSoundHandle = nil
    end
    if musicStarted then
        RestoreBackgroundMusic()
    end
    musicStarted = false
end

-- ---------------------------------------------------------------------------
-- Bausteine
-- ---------------------------------------------------------------------------

local function CreateText(parent, size, layer)
    local text = parent:CreateFontString(nil, layer or "OVERLAY")
    text:SetFont(FONT, size, "")
    text:SetTextColor(1, 1, 1)
    text:SetShadowOffset(1, -1)
    text:SetShadowColor(0, 0, 0, 0.8)
    return text
end

local function CreateCircle(parent, layer, sublevel, size)
    local texture = parent:CreateTexture(nil, layer, nil, sublevel)
    texture:SetTexture(CIRCLE)
    texture:SetSize(size, size)
    return texture
end

local function SetTextColor(text, color)
    text:SetTextColor(color[1], color[2], color[3])
end

-- ---------------------------------------------------------------------------
-- Noten-Marker
-- ---------------------------------------------------------------------------

local function CreateMarker()
    local marker = {}
    marker.frame = CreateFrame("Frame", nil, noteLayer)
    marker.frame:SetSize(NOTE_SIZE, NOTE_SIZE)

    marker.body = CreateCircle(marker.frame, "ARTWORK", 1, NOTE_SIZE)
    marker.body:SetPoint("CENTER")
    marker.shine = CreateCircle(marker.frame, "ARTWORK", 2, NOTE_SIZE - 14)
    marker.shine:SetPoint("CENTER", marker.frame, "CENTER", 0, 3)
    marker.label = CreateText(marker.frame, 13)
    marker.label:SetPoint("CENTER", marker.frame, "CENTER", 0, 0)

    -- Linie der Halte-Note liegt auf der Notenebene, damit sie über den Kopf hinaus reicht.
    marker.tail = noteLayer:CreateTexture(nil, "ARTWORK", nil, -2)
    marker.tail:SetWidth(TAIL_WIDTH)
    marker.tailCore = noteLayer:CreateTexture(nil, "ARTWORK", nil, -1)
    marker.tailCore:SetWidth(4)
    return marker
end

local function AcquireMarker(note)
    local marker = table.remove(markerPool) or CreateMarker()
    local color = LANE_COLORS[note.key]
    marker.note = note
    note.marker = marker

    marker.body:SetVertexColor(color[1], color[2], color[3], 1)
    marker.shine:SetVertexColor(1, 1, 1, 0.3)
    marker.shine:Show()
    marker.label:SetText(note.key)
    marker.label:SetTextColor(0.08, 0.08, 0.1)
    marker.tail:SetColorTexture(color[1], color[2], color[3], 0.55)
    marker.tailCore:SetColorTexture(1, 1, 1, 0.6)
    marker.tail:Hide()
    marker.tailCore:Hide()
    marker.frame:SetAlpha(1)
    marker.frame:Show()
    table.insert(activeMarkers, marker)
end

local function ReleaseMarker(marker)
    marker.frame:Hide()
    marker.tail:Hide()
    marker.tailCore:Hide()
    if marker.note then
        marker.note.marker = nil
        marker.note = nil
    end
    for index = #activeMarkers, 1, -1 do
        if activeMarkers[index] == marker then
            table.remove(activeMarkers, index)
            break
        end
    end
    table.insert(markerPool, marker)
end

local function GrayOutMarker(marker)
    marker.body:SetVertexColor(0.3, 0.3, 0.34, 1)
    marker.shine:Hide()
    marker.label:SetTextColor(0.65, 0.65, 0.7)
    marker.tail:SetColorTexture(0.3, 0.3, 0.34, 0.5)
    marker.tailCore:SetColorTexture(0, 0, 0, 0)
end

-- ---------------------------------------------------------------------------
-- Wertung
-- ---------------------------------------------------------------------------

local function ShowJudgement(text, color, subText)
    judgementText:SetText(text)
    SetTextColor(judgementText, color)
    judgementSubText:SetText(subText or "")
    popupAt = GetTime()
end

local function SetCombo(value)
    combo = value
    bestCombo = math.max(bestCombo, combo)
    local newMultiplier = GetMultiplier(combo)
    if newMultiplier > multiplier then
        Sounds.Play("chime")
    end
    if newMultiplier ~= multiplier then
        multiplier = newMultiplier
        local color = HYPE_COLORS[multiplier]
        highway:SetBackdropBorderColor(color[1], color[2], color[3], multiplier > 1 and 0.9 or 0.5)
    end
    hudDirty = true
end

local function RegisterMiss(note, text)
    note.judged = true
    counts.miss = counts.miss + 1
    judgedNotes = judgedNotes + 1
    SetCombo(0)
    if note.marker then
        GrayOutMarker(note.marker)
    end
    ShowJudgement(text, MISS_COLOR)
    missFlashAt = GetTime()
end

local function AwardHoldPoints(note, elapsed)
    local progress = math.max(0, math.min(1, (elapsed - note.t) / (note.endT - note.t)))
    local earned = math.floor(note.holdPoints * progress) * note.holdMultiplier
    if earned > note.holdAwarded then
        score = score + earned - note.holdAwarded
        note.holdAwarded = earned
        hudDirty = true
    end
end

local function FinishHold(note, completed, elapsed)
    local lane = laneViews[note.key]
    lane.holdNote = nil
    lane.holdGlow:Hide()
    note.holding = false

    if completed then
        AwardHoldPoints(note, note.endT)
        holdsCompleted = holdsCompleted + 1
        lane.flashAt = GetTime()
        ShowJudgement("GEHALTEN!", JUDGEMENTS.perfect.color, "+" .. FormatNumber(note.holdAwarded))
        if note.marker then
            ReleaseMarker(note.marker)
        end
        return
    end

    -- Der Rest der Linie fällt ausgegraut weiter, der Kopf ist bereits gespielt.
    note.tailFrom = elapsed
    if note.marker then
        note.marker.frame:Hide()
        note.marker.tail:SetColorTexture(0.3, 0.3, 0.34, 0.5)
        note.marker.tailCore:SetColorTexture(0, 0, 0, 0)
    end
    ShowJudgement("LOSGELASSEN", RELEASED_COLOR)
end

local function IsLaneHeld(lane)
    if lane.holdByMouse then
        return IsMouseButtonDown("LeftButton")
    end
    if IsKeyDown then
        return IsKeyDown(lane.holdKey) and true or false
    end
    return heldKeys[lane.holdKey] == true
end

local function UpdateHolds(elapsed)
    for _, key in ipairs(LANE_KEYS) do
        local lane = laneViews[key]
        local note = lane.holdNote
        if note then
            AwardHoldPoints(note, math.min(elapsed, note.endT))
            local held = IsLaneHeld(lane)
            if elapsed >= note.endT or (note.endT - elapsed <= HOLD_RELEASE_TOLERANCE and not held) then
                FinishHold(note, true, elapsed)
            elseif not held then
                FinishHold(note, false, elapsed)
            end
        end
    end
end

local function RegisterHit(note, timing, physicalKey, byMouse)
    local timingError = math.abs(timing)
    local judgementKey = timingError <= PERFECT_WINDOW and "perfect" or timingError <= GOOD_WINDOW and "good" or "ok"
    local judgement = JUDGEMENTS[judgementKey]

    note.judged = true
    counts[judgementKey] = counts[judgementKey] + 1
    judgedNotes = judgedNotes + 1
    judgedWeight = judgedWeight + judgement.weight
    SetCombo(combo + 1)
    score = score + judgement.points * multiplier

    local lane = laneViews[note.key]
    if note.endT then
        note.holding = true
        note.holdMultiplier = multiplier
        note.holdAwarded = 0
        lane.holdNote = note
        lane.holdKey = physicalKey
        lane.holdByMouse = byMouse
        lane.holdGlow:Show()
    elseif note.marker then
        ReleaseMarker(note.marker)
    end

    lane.flashAt = GetTime()
    local direction
    if judgementKey ~= "perfect" then
        direction = timing < 0 and "FRÜH" or "SPÄT"
    end
    ShowJudgement(judgement.text, judgement.color, direction)
end

-- Sucht unter allen offenen Noten im Trefffenster die nächste mit passender Spur. Gibt es keine,
-- kostet der Druck die nächstgelegene Note, damit wildes Drücken aller Tasten sich nicht lohnt.
local function HandlePress(laneKey, physicalKey, byMouse)
    if state ~= "running" then
        return
    end
    local lane = laneViews[laneKey]
    -- Während des Haltens kann ein weiterer Druck derselben Spur nur die Tastenwiederholung sein.
    if lane.holdNote then
        return
    end
    lane.pressedAt = GetTime()

    local elapsed = GetTime() - startedAt
    local matching, matchingError
    local nearest, nearestError
    for index = nextToExpire, #notes do
        local note = notes[index]
        local timing = elapsed - note.t
        if timing < -HIT_WINDOW then
            break
        end
        local timingError = math.abs(timing)
        if not note.judged and timingError <= HIT_WINDOW then
            if note.key == laneKey and (not matchingError or timingError < matchingError) then
                matching, matchingError = note, timingError
            end
            if not nearestError or timingError < nearestError then
                nearest, nearestError = note, timingError
            end
        end
    end

    if matching then
        RegisterHit(matching, elapsed - matching.t, physicalKey, byMouse)
    elseif nearest and nearestError <= WRONG_KEY_WINDOW then
        RegisterMiss(nearest, "FALSCH")
    end
end

-- ---------------------------------------------------------------------------
-- Songauswahl
-- ---------------------------------------------------------------------------

local function GetListMaxScroll()
    local contentHeight = #LoadSongs() * (ROW_HEIGHT + ROW_SPACING) - ROW_SPACING
    return math.max(0, contentHeight - LIST_HEIGHT), contentHeight
end

local function ApplyListScroll()
    local maxScroll, contentHeight = GetListMaxScroll()
    listScroll = math.max(0, math.min(maxScroll, listScroll))
    songList:SetPoint("TOPLEFT", songList:GetParent(), "TOPLEFT", 0, listScroll)
    listThumb:SetShown(maxScroll > 0)
    if maxScroll > 0 then
        local thumbHeight = LIST_HEIGHT * LIST_HEIGHT / contentHeight
        listThumb:SetHeight(thumbHeight)
        listThumb:SetPoint("TOPRIGHT", songList:GetParent(), "TOPRIGHT", 6, -(LIST_HEIGHT - thumbHeight) * listScroll / maxScroll)
    end
end

-- Hält den markierten Song im sichtbaren Bereich der Liste.
local function ScrollToSelected()
    for index, entry in ipairs(LoadSongs()) do
        if entry.id == selectedId then
            local top = (index - 1) * (ROW_HEIGHT + ROW_SPACING)
            if top < listScroll then
                listScroll = top
            elseif top + ROW_HEIGHT > listScroll + LIST_HEIGHT then
                listScroll = top + ROW_HEIGHT - LIST_HEIGHT
            end
        end
    end
    ApplyListScroll()
end

local function RefreshDetails()
    local entry = songsById[selectedId]
    if not entry then
        detailTitle:SetText("")
        detailInfo:SetText("")
        playButton:Disable()
        return
    end
    playButton:Enable()
    detailTitle:SetText(entry.song.title)
    local guildName = addonTable.Leaderboard.GetGuildName()
    detailInfo:SetText(guildName and ("Bestenliste der Gilde " .. guildName) or "Bestenliste (keine Gilde - nur deine Rekorde)")

    local entries = addonTable.Leaderboard.GetEntries(GAME_ID, entry.id)
    -- Ist man selbst nicht in den Top 5, ersetzt die eigene Platzierung die letzte Zeile.
    local shown = {}
    local ownRank
    for rank, item in ipairs(entries) do
        if item.isMe then
            ownRank = rank
        end
        if rank <= DETAIL_ROWS then
            shown[rank] = { rank = rank, entry = item }
        end
    end
    if ownRank and ownRank > DETAIL_ROWS then
        shown[DETAIL_ROWS] = { rank = ownRank, entry = entries[ownRank] }
    end

    for index, row in ipairs(detailRows) do
        local item = shown[index]
        row:SetShown(item ~= nil)
        if item then
            local color = item.entry.isMe and { 0.4, 0.85, 1 } or item.rank == 1 and { 1, 0.82, 0.2 } or { 0.9, 0.9, 0.92 }
            row.rank:SetText(item.rank .. ".")
            row.name:SetText(item.entry.name)
            row.accuracy:SetText(item.entry.lines .. "%")
            row.score:SetText(FormatNumber(item.entry.score))
            SetTextColor(row.name, color)
            SetTextColor(row.score, color)
        end
    end
    detailEmpty:SetShown(#entries == 0)
end

local function RefreshSongList()
    for index, entry in ipairs(LoadSongs()) do
        local row = songRows[index]
        local best = addonTable.Leaderboard.GetPersonalBest(GAME_ID, entry.id)
        row.selected:SetShown(entry.id == selectedId)
        row.bar:SetShown(entry.id == selectedId)
        if best > 0 then
            row.record:SetText(FormatNumber(best))
            row.record:SetTextColor(1, 0.82, 0.2)
            local rank = GetOwnRank(entry.id)
            row.rank:SetText(rank and ("Platz " .. rank) or "")
        else
            row.record:SetText("Kein Rekord")
            row.record:SetTextColor(0.5, 0.52, 0.58)
            row.rank:SetText("")
        end
    end
    RefreshDetails()
end

local function SelectSong(songId)
    if not songsById[songId] then
        return
    end
    selectedId = songId
    RefreshSongList()
    ScrollToSelected()
end

-- ---------------------------------------------------------------------------
-- Tastatur
-- ---------------------------------------------------------------------------

local function WantsKeyboard()
    return state == "running"
end

-- Propagation ist im Kampf gesperrt, daher wird die Tastatur nur außerhalb des Kampfes
-- umgeschaltet (Nachholen im OnUpdate). Bis dahin lassen sich die Kreise anklicken.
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
    local laneKey = KEY_LANES[key]
    local handled = state == "running" and not IsControlKeyDown() and not IsAltKeyDown()
        and (laneKey ~= nil or key == "P" or key == "ESCAPE")
    SetPropagation(not handled)
    if not handled then
        return
    end

    if not laneKey then
        GuitarHero.Pause()
        return
    end
    -- Gedrückt gehaltene Tasten wiederholen sich, das ist kein neuer Anschlag.
    if heldKeys[key] then
        return
    end
    heldKeys[key] = true
    HandlePress(laneKey, key, false)
end

local function OnKeyUp(key)
    heldKeys[key] = nil
    SetPropagation(true)
end

-- ---------------------------------------------------------------------------
-- Spielablauf
-- ---------------------------------------------------------------------------

local function UpdateHud()
    hudDirty = false
    scoreText:SetText(FormatNumber(score))
    local color = HYPE_COLORS[multiplier]
    multiplierText:SetText("x" .. multiplier)
    SetTextColor(multiplierText, color)
    comboText:SetText(combo > 0 and (combo .. "\nCOMBO") or "")
    if judgedNotes > 0 then
        accuracyText:SetText(math.floor(judgedWeight / judgedNotes * 100 + 0.5) .. "%")
    else
        accuracyText:SetText("-")
    end
    local best = math.max(previousBest, score)
    recordText:SetText(best > 0 and ("Rekord: " .. FormatNumber(best)) or "Noch kein Rekord")
end

local function ClearRoundVisuals()
    for index = #activeMarkers, 1, -1 do
        ReleaseMarker(activeMarkers[index])
    end
    for _, lane in pairs(laneViews) do
        if lane.holdNote then
            lane.holdNote.holding = false
            lane.holdNote = nil
        end
        lane.holdGlow:Hide()
        lane.flashAt = nil
        lane.pressedAt = nil
        lane.flash:SetAlpha(0)
    end
    for _, line in ipairs(beatLines) do
        line:Hide()
    end
    countdownText:SetText("")
    popupAt = nil
    missFlashAt = nil
    judgementText:SetAlpha(0)
    judgementSubText:SetAlpha(0)
    missFlash:SetAlpha(0)
    wipe(heldKeys)
end

local function ShowOverlay()
    overlay:Show()
end

local function ShowResults(isRecord)
    local accuracy = #notes > 0 and judgedWeight / #notes or 0
    local rank = GetRank(accuracy)
    overlayTitle:SetText(rank.rank)
    overlayTitle:SetFont(FONT, 54, "")
    SetTextColor(overlayTitle, rank.color)
    overlaySong:SetText(current.song.title)
    overlayScore:SetText(FormatNumber(score) .. " Punkte")

    local lines = {
        string.format("Genauigkeit  %d%%", math.floor(accuracy * 100 + 0.5)),
        "Beste Combo  " .. bestCombo,
        string.format("|cff73ff8cPerfekt %d|r  |cffffe64dGut %d|r  |cffff9e40OK %d|r  |cffff4747Miss %d|r",
            counts.perfect, counts.good, counts.ok, counts.miss),
    }
    if holdCount > 0 then
        table.insert(lines, string.format("Gehalten  %d / %d", holdsCompleted, holdCount))
    end
    local ownRank = GetOwnRank(current.id)
    if ownRank then
        table.insert(lines, "Platz " .. ownRank .. " in der Bestenliste")
    end
    overlayStats:SetText(table.concat(lines, "\n"))

    local badges = {}
    if counts.miss == 0 and #notes > 0 then
        table.insert(badges, "|cffffcc33FULL COMBO!|r")
    end
    if isRecord then
        table.insert(badges, "|cff66d9ffNEUER REKORD!|r")
    elseif previousBest > 0 then
        table.insert(badges, "Rekord: " .. FormatNumber(previousBest))
    end
    overlayBadges:SetText(table.concat(badges, "   "))
    retryButton:SetText("Nochmal")
    ShowOverlay()
end

local function FinishSong()
    StopMusic()
    for index = nextToExpire, #notes do
        local note = notes[index]
        if not note.judged then
            note.judged = true
            counts.miss = counts.miss + 1
            judgedNotes = judgedNotes + 1
        end
    end
    nextToExpire = #notes + 1
    ClearRoundVisuals()
    state = "over"

    local accuracy = #notes > 0 and judgedWeight / #notes or 0
    local isRecord = addonTable.Leaderboard.SubmitScore(GAME_ID, current.id, score,
        math.floor(accuracy * 100 + 0.5))
    if isRecord then
        Sounds.Play("record")
    else
        Sounds.Play("win")
    end
    UpdateHud()
    ShowResults(isRecord)
    RefreshKeyboard()
end

local function StartMusic()
    musicStarted = true
    local soundStarted
    soundStarted, songSoundHandle = PlaySoundFile(current.song.music, "SFX")
    if soundStarted then
        MuteBackgroundMusic()
    else
        songSoundHandle = nil
        print(PREFIX .. "Song konnte nicht abgespielt werden: " .. current.song.title)
    end
    countdownText:SetText("LOS!")
    Sounds.Play("start")
end

local function UpdateBeatLines(elapsed)
    local song = current.song
    local firstBeat = math.ceil((elapsed - song.beatOffset - HIT_Y / NOTE_SPEED) / beatDuration)
    for index, line in ipairs(beatLines) do
        local beat = firstBeat + index - 1
        local untilBeat = song.beatOffset + beat * beatDuration - elapsed
        if untilBeat > NOTE_TRAVEL_SECONDS then
            line:Hide()
        else
            line:ClearAllPoints()
            line:SetPoint("CENTER", highway, "BOTTOM", 0, HIT_Y + untilBeat * NOTE_SPEED)
            line:SetAlpha(beat % 4 == 0 and 0.3 or 0.1)
            line:Show()
        end
    end
end

local function UpdateMarkers(elapsed, now)
    for index = #activeMarkers, 1, -1 do
        local marker = activeMarkers[index]
        local note = marker.note
        if (note.endT or note.t) - elapsed < -NOTE_TAIL_SECONDS then
            ReleaseMarker(marker)
        else
            local laneX = laneViews[note.key].x
            -- Beim Halten bleibt der Kopf im Kreis stehen und die Linie wird von unten aufgezehrt.
            local headY = note.holding and HIT_Y or HIT_Y + (note.t - elapsed) * NOTE_SPEED
            marker.frame:ClearAllPoints()
            marker.frame:SetPoint("CENTER", highway, "BOTTOMLEFT", laneX, headY)

            if note.endT then
                local tailFrom = note.holding and math.max(elapsed, note.t) or note.tailFrom or note.t
                local tailHeight = (note.endT - tailFrom) * NOTE_SPEED
                if tailHeight >= 1 then
                    local tailBottom = HIT_Y + (tailFrom - elapsed) * NOTE_SPEED
                    marker.tail:ClearAllPoints()
                    marker.tail:SetPoint("BOTTOM", highway, "BOTTOMLEFT", laneX, tailBottom)
                    marker.tail:SetHeight(tailHeight)
                    marker.tail:Show()
                    marker.tailCore:ClearAllPoints()
                    marker.tailCore:SetPoint("BOTTOM", highway, "BOTTOMLEFT", laneX, tailBottom)
                    marker.tailCore:SetHeight(tailHeight)
                    marker.tailCore:SetAlpha(note.holding and 0.75 + 0.25 * math.sin(now * 24) or 1)
                    marker.tailCore:Show()
                else
                    marker.tail:Hide()
                    marker.tailCore:Hide()
                end
            end
            marker.frame:SetAlpha(note.judged and not note.holding and 0.55 or 1)
        end
    end
end

local function UpdateEffects(now)
    for _, lane in pairs(laneViews) do
        local flashAge = lane.flashAt and now - lane.flashAt
        local pressAge = lane.pressedAt and now - lane.pressedAt
        local alpha = 0
        if flashAge and flashAge < FLASH_SECONDS then
            alpha = 0.85 * (1 - flashAge / FLASH_SECONDS)
        elseif pressAge and pressAge < FLASH_SECONDS then
            alpha = 0.3 * (1 - pressAge / FLASH_SECONDS)
        end
        if lane.holdNote then
            alpha = math.max(alpha, 0.45 + 0.15 * math.sin(now * 18))
        end
        lane.flash:SetAlpha(alpha)
    end

    if popupAt then
        local age = now - popupAt
        if age >= POPUP_SECONDS then
            popupAt = nil
            judgementText:SetAlpha(0)
            judgementSubText:SetAlpha(0)
        else
            local alpha = age < POPUP_SECONDS * 0.6 and 1 or 1 - (age - POPUP_SECONDS * 0.6) / (POPUP_SECONDS * 0.4)
            judgementText:SetAlpha(alpha)
            judgementSubText:SetAlpha(alpha)
            judgementText:SetPoint("CENTER", highway, "BOTTOM", 0, HIT_Y + 70 + age * 20)
        end
    end

    if missFlashAt then
        local age = now - missFlashAt
        if age >= MISS_FLASH_SECONDS then
            missFlashAt = nil
            missFlash:SetAlpha(0)
        else
            missFlash:SetAlpha(0.5 * (1 - age / MISS_FLASH_SECONDS))
        end
    end
end

local function UpdateGame(now)
    local elapsed = now - startedAt

    if not musicStarted then
        if elapsed < 0 then
            local number = math.ceil(-elapsed)
            if number ~= lastCountdown then
                lastCountdown = number
                countdownText:SetText(tostring(number))
                Sounds.Play("countdown")
            end
        else
            StartMusic()
        end
    elseif elapsed > 0.7 and countdownText:GetText() ~= "" then
        countdownText:SetText("")
    end

    while nextToSpawn <= #notes and notes[nextToSpawn].t - elapsed <= NOTE_TRAVEL_SECONDS do
        local note = notes[nextToSpawn]
        nextToSpawn = nextToSpawn + 1
        if not note.judged and elapsed <= note.t + NOTE_TAIL_SECONDS then
            AcquireMarker(note)
        end
    end

    while nextToExpire <= #notes and elapsed > notes[nextToExpire].t + HIT_WINDOW do
        local note = notes[nextToExpire]
        nextToExpire = nextToExpire + 1
        if not note.judged then
            RegisterMiss(note, "MISS")
        end
    end

    UpdateHolds(elapsed)
    UpdateMarkers(elapsed, now)
    UpdateBeatLines(elapsed)

    local duration = current.song.duration
    progressBar:SetWidth(math.max(1, HUD_WIDTH * math.max(0, math.min(1, elapsed / duration))))
    local remaining = math.ceil(duration - math.max(0, elapsed))
    if remaining ~= lastSecond then
        lastSecond = remaining
        timeText:SetText(FormatTime(remaining))
    end
    if hudDirty then
        UpdateHud()
    end

    if elapsed >= duration then
        FinishSong()
    end
end

local function ShowSelect()
    StopMusic()
    ClearRoundVisuals()
    state = "select"
    overlay:Hide()
    gamePanel:Hide()
    selectPanel:Show()
    if not songsById[selectedId] and songs[1] then
        selectedId = songs[1].id
    end
    RefreshSongList()
    ScrollToSelected()
    if root then
        RefreshKeyboard()
    end
end

local function StartSong(songId)
    local entry = songsById[songId]
    if not entry then
        ShowSelect()
        return
    end

    StopMusic()
    ClearRoundVisuals()
    current = entry
    selectedId = entry.id
    notes, holdCount = BuildNotes(entry)
    beatDuration = 60 / entry.song.bpm
    nextToSpawn = 1
    nextToExpire = 1
    counts = { perfect = 0, good = 0, ok = 0, miss = 0 }
    score = 0
    combo = 0
    bestCombo = 0
    multiplier = 1
    judgedWeight = 0
    judgedNotes = 0
    holdsCompleted = 0
    lastCountdown = nil
    lastSecond = nil
    previousBest = addonTable.Leaderboard.GetPersonalBest(GAME_ID, entry.id)
    startedAt = GetTime() + COUNTDOWN_SECONDS
    musicStarted = false

    songText:SetText(entry.song.title)
    timeText:SetText(FormatTime(entry.song.duration))
    progressBar:SetWidth(1)
    highway:SetBackdropBorderColor(HYPE_COLORS[1][1], HYPE_COLORS[1][2], HYPE_COLORS[1][3], 0.5)
    hintText:SetShown(InCombatLockdown())
    UpdateHud()

    selectPanel:Hide()
    overlay:Hide()
    gamePanel:Show()
    state = "running"
    RefreshKeyboard()
end

-- ---------------------------------------------------------------------------
-- Aufbau: Songauswahl
-- ---------------------------------------------------------------------------

local function CreateSongRow(parent, index, entry)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(LIST_WIDTH, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(index - 1) * (ROW_HEIGHT + ROW_SPACING))
    row:RegisterForClicks("LeftButtonUp")

    local background = row:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(1, 1, 1, 0.045)

    row.selected = row:CreateTexture(nil, "BORDER")
    row.selected:SetAllPoints()
    row.selected:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.2)

    row.bar = row:CreateTexture(nil, "ARTWORK")
    row.bar:SetWidth(3)
    row.bar:SetPoint("TOPLEFT")
    row.bar:SetPoint("BOTTOMLEFT")
    row.bar:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)

    local hover = row:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, 0.06)

    local song = entry.song
    local title = CreateText(row, 12)
    title:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -5)
    title:SetWidth(232)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    title:SetText(song.title)

    local info = CreateText(row, 10)
    info:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 10, 5)
    info:SetTextColor(0.6, 0.62, 0.68)
    info:SetText(DifficultyLabel(song.difficulty) .. "  |cff8899aa" .. FormatTime(song.duration) ..
        "  ·  " .. math.floor(song.bpm + 0.5) .. " BPM|r")

    row.record = CreateText(row, 11)
    row.record:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -5)

    row.rank = CreateText(row, 10)
    row.rank:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -10, 5)
    row.rank:SetTextColor(0.4, 0.85, 1)

    row:SetScript("OnClick", function()
        Sounds.Play("select")
        SelectSong(entry.id)
    end)
    row:SetScript("OnDoubleClick", function()
        StartSong(entry.id)
    end)
    return row
end

local function CreateSelectPanel()
    selectPanel = CreateFrame("Frame", nil, root)
    selectPanel:SetAllPoints()

    local heading = CreateText(selectPanel, 15)
    heading:SetPoint("TOPLEFT", selectPanel, "TOPLEFT", 14, -12)
    heading:SetText("Song wählen")
    SetTextColor(heading, ACCENT)

    local hint = CreateText(selectPanel, 10)
    hint:SetPoint("BOTTOMRIGHT", selectPanel, "TOPRIGHT", -14, -27)
    hint:SetTextColor(0.55, 0.57, 0.63)
    hint:SetText("Doppelklick startet sofort")

    local viewport = CreateFrame("Frame", nil, selectPanel)
    viewport:SetSize(LIST_WIDTH, LIST_HEIGHT)
    viewport:SetPoint("TOPLEFT", selectPanel, "TOPLEFT", 14, -LIST_TOP)
    if viewport.SetClipsChildren then
        viewport:SetClipsChildren(true)
    end

    songList = CreateFrame("Frame", nil, viewport)
    songList:SetSize(LIST_WIDTH, 1)
    songList:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, 0)
    for index, entry in ipairs(LoadSongs()) do
        songRows[index] = CreateSongRow(songList, index, entry)
    end

    local track = selectPanel:CreateTexture(nil, "ARTWORK")
    track:SetWidth(2)
    track:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 6, 0)
    track:SetPoint("BOTTOMRIGHT", viewport, "BOTTOMRIGHT", 6, 0)
    track:SetColorTexture(1, 1, 1, 0.06)
    track:SetShown(GetListMaxScroll() > 0)

    listThumb = selectPanel:CreateTexture(nil, "OVERLAY")
    listThumb:SetWidth(2)
    listThumb:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.8)

    viewport:EnableMouseWheel(true)
    viewport:SetScript("OnMouseWheel", function(_, delta)
        listScroll = listScroll - delta * (ROW_HEIGHT + ROW_SPACING)
        ApplyListScroll()
    end)

    -- Details und Bestenliste des markierten Songs
    local detail = CreateFrame("Frame", nil, selectPanel)
    detail:SetPoint("TOPLEFT", viewport, "BOTTOMLEFT", 0, -10)
    detail:SetPoint("BOTTOMRIGHT", selectPanel, "BOTTOMRIGHT", -14, 10)
    local detailBackground = detail:CreateTexture(nil, "BACKGROUND")
    detailBackground:SetAllPoints()
    detailBackground:SetColorTexture(0, 0, 0, 0.3)
    local detailLine = detail:CreateTexture(nil, "ARTWORK")
    detailLine:SetHeight(1)
    detailLine:SetPoint("TOPLEFT")
    detailLine:SetPoint("TOPRIGHT")
    detailLine:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.6)

    detailTitle = CreateText(detail, 13)
    detailTitle:SetPoint("TOPLEFT", detail, "TOPLEFT", 8, -7)
    detailTitle:SetPoint("RIGHT", detail, "RIGHT", -8, 0)
    detailTitle:SetJustifyH("LEFT")
    detailTitle:SetWordWrap(false)
    detailTitle:SetTextColor(1, 0.9, 0.75)

    detailInfo = CreateText(detail, 10)
    detailInfo:SetPoint("TOPLEFT", detailTitle, "BOTTOMLEFT", 0, -3)
    detailInfo:SetPoint("RIGHT", detail, "RIGHT", -8, 0)
    detailInfo:SetJustifyH("LEFT")
    detailInfo:SetWordWrap(false)
    detailInfo:SetTextColor(0.55, 0.57, 0.63)

    for index = 1, DETAIL_ROWS do
        local row = CreateFrame("Frame", nil, detail)
        row:SetHeight(DETAIL_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", detail, "TOPLEFT", 8, -42 - (index - 1) * DETAIL_ROW_HEIGHT)
        row:SetPoint("RIGHT", detail, "RIGHT", -8, 0)

        row.rank = CreateText(row, 10)
        row.rank:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.rank:SetTextColor(0.55, 0.57, 0.63)

        row.name = CreateText(row, 11)
        row.name:SetPoint("LEFT", row, "LEFT", 22, 0)
        row.name:SetWidth(170)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)

        row.accuracy = CreateText(row, 10)
        row.accuracy:SetPoint("RIGHT", row, "RIGHT", -78, 0)
        row.accuracy:SetTextColor(0.6, 0.62, 0.68)

        row.score = CreateText(row, 11)
        row.score:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        detailRows[index] = row
    end

    detailEmpty = CreateText(detail, 11)
    detailEmpty:SetPoint("TOP", detail, "TOP", 0, -58)
    detailEmpty:SetTextColor(0.55, 0.57, 0.63)
    detailEmpty:SetText("Noch niemand hat diesen Song gespielt.")

    playButton = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
    playButton:SetSize(150, 24)
    playButton:SetPoint("BOTTOM", detail, "BOTTOM", 0, 8)
    playButton:SetText("Spielen")
    playButton:SetScript("OnClick", function()
        StartSong(selectedId)
    end)
end

-- ---------------------------------------------------------------------------
-- Aufbau: Spielfeld
-- ---------------------------------------------------------------------------

local function CreateLane(index, key)
    local color = LANE_COLORS[key]
    local left = (index - 1) * LANE_WIDTH
    local lane = { key = key, x = left + LANE_WIDTH / 2 }

    local strip = highway:CreateTexture(nil, "BACKGROUND", nil, 1)
    strip:SetPoint("TOPLEFT", highway, "TOPLEFT", left, 0)
    strip:SetSize(LANE_WIDTH, HIGHWAY_HEIGHT)
    strip:SetColorTexture(color[1], color[2], color[3], 0.05)

    if index > 1 then
        local separator = highway:CreateTexture(nil, "BACKGROUND", nil, 2)
        separator:SetWidth(1)
        separator:SetPoint("TOPLEFT", highway, "TOPLEFT", left, 0)
        separator:SetPoint("BOTTOMLEFT", highway, "BOTTOMLEFT", left, 0)
        separator:SetColorTexture(1, 1, 1, 0.08)
    end

    -- Leuchtet beim Halten die ganze Spur hinauf.
    lane.holdGlow = highway:CreateTexture(nil, "BACKGROUND", nil, 3)
    lane.holdGlow:SetPoint("BOTTOMLEFT", highway, "BOTTOMLEFT", left, 0)
    lane.holdGlow:SetSize(LANE_WIDTH, HIGHWAY_HEIGHT)
    lane.holdGlow:SetColorTexture(1, 1, 1, 1)
    lane.holdGlow:SetGradient("VERTICAL", CreateColor(color[1], color[2], color[3], 0.28),
        CreateColor(color[1], color[2], color[3], 0))
    lane.holdGlow:Hide()

    local pad = CreateFrame("Button", nil, highway)
    pad:SetSize(PAD_SIZE, PAD_SIZE)
    pad:SetPoint("CENTER", highway, "BOTTOMLEFT", lane.x, HIT_Y)
    pad:SetFrameLevel(highway:GetFrameLevel() + 1)

    local ring = CreateCircle(pad, "ARTWORK", 0, PAD_SIZE)
    ring:SetPoint("CENTER")
    ring:SetVertexColor(color[1], color[2], color[3], 0.9)
    local inner = CreateCircle(pad, "ARTWORK", 1, PAD_SIZE - 6)
    inner:SetPoint("CENTER")
    inner:SetVertexColor(0.04, 0.04, 0.06, 0.92)
    lane.flash = CreateCircle(pad, "ARTWORK", 2, PAD_SIZE - 6)
    lane.flash:SetPoint("CENTER")
    lane.flash:SetVertexColor(color[1], color[2], color[3], 1)
    lane.flash:SetAlpha(0)

    local label = CreateText(pad, 13)
    label:SetPoint("CENTER", pad, "CENTER", 0, 0)
    label:SetText(key)
    SetTextColor(label, color)

    -- Mit der Maus spielbar, falls die Tastatur im Kampf nicht umgeschaltet werden kann.
    pad:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            HandlePress(key, nil, true)
        end
    end)

    laneViews[key] = lane
end

local function CreateHud()
    local hud = CreateFrame("Frame", nil, gamePanel)
    hud:SetSize(HUD_WIDTH, 42)
    hud:SetPoint("TOP", gamePanel, "TOP", 0, -HUD_TOP)

    songText = CreateText(hud, 11)
    songText:SetPoint("TOPLEFT", hud, "TOPLEFT", 0, 0)
    songText:SetWidth(HUD_WIDTH - 50)
    songText:SetJustifyH("LEFT")
    songText:SetWordWrap(false)
    songText:SetTextColor(0.8, 0.82, 0.88)

    timeText = CreateText(hud, 11)
    timeText:SetPoint("TOPRIGHT", hud, "TOPRIGHT", 0, 0)
    timeText:SetTextColor(0.8, 0.82, 0.88)

    scoreText = CreateText(hud, 18)
    scoreText:SetPoint("TOPLEFT", songText, "BOTTOMLEFT", 0, -3)

    recordText = CreateText(hud, 11)
    recordText:SetPoint("TOPRIGHT", timeText, "BOTTOMRIGHT", 0, -7)
    recordText:SetTextColor(1, 0.82, 0.2)

    local track = hud:CreateTexture(nil, "BACKGROUND")
    track:SetSize(HUD_WIDTH, 3)
    track:SetPoint("BOTTOMLEFT", hud, "BOTTOMLEFT", 0, 0)
    track:SetColorTexture(1, 1, 1, 0.1)

    progressBar = hud:CreateTexture(nil, "ARTWORK")
    progressBar:SetSize(1, 3)
    progressBar:SetPoint("BOTTOMLEFT", hud, "BOTTOMLEFT", 0, 0)
    progressBar:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)

    -- Seitenleisten neben der Notenbahn
    multiplierText = CreateText(gamePanel, 22)
    multiplierText:SetPoint("CENTER", gamePanel, "TOPLEFT", SIDE_WIDTH / 2, -(HIGHWAY_TOP + HIGHWAY_HEIGHT * 0.45))

    comboText = CreateText(gamePanel, 10)
    comboText:SetPoint("TOP", multiplierText, "BOTTOM", 0, -4)
    comboText:SetTextColor(0.75, 0.77, 0.83)

    accuracyText = CreateText(gamePanel, 14)
    accuracyText:SetPoint("CENTER", gamePanel, "TOPRIGHT", -SIDE_WIDTH / 2, -(HIGHWAY_TOP + HIGHWAY_HEIGHT * 0.45))

    local accuracyLabel = CreateText(gamePanel, 9)
    accuracyLabel:SetPoint("TOP", accuracyText, "BOTTOM", 0, -4)
    accuracyLabel:SetTextColor(0.6, 0.62, 0.68)
    accuracyLabel:SetText("GENAU")
end

local function CreateGamePanel()
    gamePanel = CreateFrame("Frame", nil, root)
    gamePanel:SetAllPoints()
    gamePanel:Hide()

    CreateHud()

    highway = CreateFrame("Frame", nil, gamePanel, "BackdropTemplate")
    highway:SetSize(HIGHWAY_WIDTH, HIGHWAY_HEIGHT)
    highway:SetPoint("TOP", gamePanel, "TOP", 0, -HIGHWAY_TOP)
    highway:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    highway:SetBackdropColor(0.02, 0.02, 0.04, 0.9)
    highway:SetBackdropBorderColor(HYPE_COLORS[1][1], HYPE_COLORS[1][2], HYPE_COLORS[1][3], 0.5)
    if highway.SetClipsChildren then
        highway:SetClipsChildren(true)
    end

    for index = 1, BEAT_LINE_COUNT do
        local line = highway:CreateTexture(nil, "BACKGROUND", nil, 4)
        line:SetSize(HIGHWAY_WIDTH, 1)
        line:SetColorTexture(1, 1, 1, 1)
        line:Hide()
        beatLines[index] = line
    end

    local hitLine = highway:CreateTexture(nil, "BACKGROUND", nil, 5)
    hitLine:SetSize(HIGHWAY_WIDTH, 2)
    hitLine:SetPoint("CENTER", highway, "BOTTOM", 0, HIT_Y)
    hitLine:SetColorTexture(1, 1, 1, 0.18)

    missFlash = highway:CreateTexture(nil, "BACKGROUND", nil, 6)
    missFlash:SetPoint("BOTTOMLEFT")
    missFlash:SetPoint("BOTTOMRIGHT")
    missFlash:SetHeight(110)
    missFlash:SetColorTexture(1, 1, 1, 1)
    missFlash:SetGradient("VERTICAL", CreateColor(MISS_COLOR[1], MISS_COLOR[2], MISS_COLOR[3], 0.6),
        CreateColor(MISS_COLOR[1], MISS_COLOR[2], MISS_COLOR[3], 0))
    missFlash:SetAlpha(0)

    for index, key in ipairs(LANE_KEYS) do
        CreateLane(index, key)
    end

    noteLayer = CreateFrame("Frame", nil, highway)
    noteLayer:SetAllPoints()
    noteLayer:SetFrameLevel(highway:GetFrameLevel() + 5)

    local fxLayer = CreateFrame("Frame", nil, highway)
    fxLayer:SetAllPoints()
    fxLayer:SetFrameLevel(highway:GetFrameLevel() + 10)

    judgementText = CreateText(fxLayer, 18)
    judgementText:SetPoint("CENTER", highway, "BOTTOM", 0, HIT_Y + 70)
    judgementText:SetAlpha(0)

    judgementSubText = CreateText(fxLayer, 10)
    judgementSubText:SetPoint("TOP", judgementText, "BOTTOM", 0, -2)
    judgementSubText:SetTextColor(0.85, 0.87, 0.92)
    judgementSubText:SetAlpha(0)

    countdownText = CreateText(fxLayer, 40)
    countdownText:SetPoint("CENTER", highway, "CENTER", 0, 40)
    countdownText:SetTextColor(1, 0.84, 0.25)

    hintText = CreateText(fxLayer, 10)
    hintText:SetPoint("TOP", highway, "TOP", 0, -10)
    hintText:SetWidth(HIGHWAY_WIDTH - 16)
    hintText:SetTextColor(1, 0.82, 0.2)
    hintText:SetText("Im Kampf gestartet: Kreise anklicken,\ndie Tasten gehen nach dem Kampf.")
    hintText:Hide()
end

local function CreateOverlay()
    overlay = CreateFrame("Frame", nil, root)
    -- Vor dem Anlegen der Buttons setzen, damit sie mit hochrutschen und über der Notenbahn liegen.
    overlay:SetFrameLevel(root:GetFrameLevel() + 30)
    overlay:SetAllPoints()
    overlay:EnableMouse(true)
    overlay:Hide()

    local background = overlay:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0, 0, 0, 0.82)

    overlayTitle = CreateText(overlay, 54)
    overlayTitle:SetPoint("TOP", overlay, "TOP", 0, -70)

    overlaySong = CreateText(overlay, 12)
    overlaySong:SetPoint("TOP", overlayTitle, "BOTTOM", 0, -8)
    overlaySong:SetWidth(330)
    overlaySong:SetTextColor(0.8, 0.82, 0.88)

    overlayScore = CreateText(overlay, 20)
    overlayScore:SetPoint("TOP", overlaySong, "BOTTOM", 0, -12)

    overlayStats = CreateText(overlay, 11)
    overlayStats:SetPoint("TOP", overlayScore, "BOTTOM", 0, -12)
    overlayStats:SetWidth(330)
    overlayStats:SetSpacing(4)
    overlayStats:SetTextColor(0.85, 0.87, 0.92)

    overlayBadges = CreateText(overlay, 12)
    overlayBadges:SetPoint("TOP", overlayStats, "BOTTOM", 0, -14)
    overlayBadges:SetWidth(330)

    retryButton = CreateFrame("Button", nil, overlay, "UIPanelButtonTemplate")
    retryButton:SetSize(120, 24)
    retryButton:SetPoint("TOPRIGHT", overlayBadges, "BOTTOM", -4, -18)
    retryButton:SetScript("OnClick", function()
        StartSong(current and current.id)
    end)

    backButton = CreateFrame("Button", nil, overlay, "UIPanelButtonTemplate")
    backButton:SetSize(120, 24)
    backButton:SetPoint("TOPLEFT", overlayBadges, "BOTTOM", 4, -18)
    backButton:SetText("Songauswahl")
    backButton:SetScript("OnClick", function()
        Sounds.Play("select")
        ShowSelect()
    end)
end

-- ---------------------------------------------------------------------------
-- Schnittstelle für das Flugspiele-Menü
-- ---------------------------------------------------------------------------

function GuitarHero.Create(parent)
    root = CreateFrame("Frame", nil, parent)
    root:SetAllPoints()

    CreateSelectPanel()
    CreateGamePanel()
    CreateOverlay()

    root:SetScript("OnKeyDown", function(_, key)
        OnKeyDown(key)
    end)
    root:SetScript("OnKeyUp", function(_, key)
        OnKeyUp(key)
    end)
    root:SetScript("OnHide", function()
        wipe(heldKeys)
    end)
    root:SetScript("OnUpdate", function()
        if keyboardEnabled ~= WantsKeyboard() then
            RefreshKeyboard()
        end
        if not gamePanel:IsShown() then
            return
        end
        local now = GetTime()
        if state == "running" then
            UpdateGame(now)
            if hintText:IsShown() and keyboardEnabled then
                hintText:Hide()
            end
        end
        UpdateEffects(now)
    end)

    -- Neue Rekorde der Gilde sofort in der Auswahl zeigen.
    addonTable.Leaderboard.RegisterListener(function()
        if state == "select" and root:IsVisible() then
            RefreshSongList()
        end
    end)

    -- Bei /reload oder Logout mitten im Song darf die Musik nicht stumm bleiben.
    root:RegisterEvent("PLAYER_LOGOUT")
    root:SetScript("OnEvent", function()
        local volume = musicVolumeBeforeGame or musicVolumeRestoring
        if volume ~= nil then
            SetCVar("Sound_MusicVolume", string.format("%.3f", volume))
        end
    end)

    return root
end

-- Ohne Modus geht es zur Songauswahl, mit Song-ID direkt in den Song.
function GuitarHero.Start(modeId)
    if modeId and songsById[modeId] then
        StartSong(modeId)
    else
        ShowSelect()
    end
end

-- Die Musik lässt sich nicht anhalten: Pause stoppt den Song, gewertet wird er nicht.
function GuitarHero.Pause()
    if state ~= "running" then
        return
    end
    StopMusic()
    ClearRoundVisuals()
    state = "stopped"
    Sounds.Play("pause")

    overlayTitle:SetText("GESTOPPT")
    overlayTitle:SetFont(FONT, 26, "")
    overlayTitle:SetTextColor(1, 0.84, 0.25)
    overlaySong:SetText(current.song.title)
    overlayScore:SetText(FormatNumber(score) .. " Punkte")
    overlayStats:SetText("Die Musik lässt sich nicht pausieren.\nNur zu Ende gespielte Songs kommen in die Bestenliste.")
    overlayBadges:SetText("")
    retryButton:SetText("Neu starten")
    ShowOverlay()
    RefreshKeyboard()
end

function GuitarHero.IsPaused()
    return state == "stopped"
end

function GuitarHero.Stop(reason)
    if state == "running" and reason == "flightEnded" and current then
        print(PREFIX .. "Gelandet! Guitar Hero (" .. current.song.title .. ") wurde gestoppt.")
    end
    StopMusic()
    if root then
        ClearRoundVisuals()
    end
    state = "idle"
    if overlay then
        overlay:Hide()
    end
    if root then
        RefreshKeyboard()
    end
end

-- Song, der in der Bestenliste zuerst gezeigt wird (zuletzt gewählt).
function GuitarHero.GetLeaderboardMode()
    return songsById[selectedId] and selectedId or nil
end

local modes = {}
for _, entry in ipairs(LoadSongs()) do
    table.insert(modes, { id = entry.id, title = entry.song.title })
end
selectedId = modes[1] and modes[1].id

if #modes > 0 then
    table.insert(addonTable.FlightGames, {
        id = GAME_ID,
        title = "Guitar Hero",
        description = "Song wählen, Noten treffen, Gilde schlagen.",
        accent = { 0.95, 0.35, 0.6 },
        monogram = "G",
        modes = modes,
        -- Der Modus (Song) wird im Spiel gewählt, die Karte zeigt nur einen Spielen-Button.
        selectModeInGame = true,
        playLabel = "Spielen",
        scoreLabel = "PUNKTE",
        secondaryLabel = "GENAU",
        formatSecondary = function(value)
            return value .. "%"
        end,
        module = GuitarHero,
    })
end
