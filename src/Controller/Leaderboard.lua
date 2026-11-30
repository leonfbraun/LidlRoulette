local addonName, addonTable = ...

-- Gilden-Bestenliste für die Flugspiele.
-- Jeder Spieler schickt seine Bestwerte in den Gildenkanal. Beim Login wird die Liste bei den
-- anderen angefragt. Die Antworten enthalten auch die Top-Einträge, die jemand von anderen kennt,
-- damit sich Rekorde auch zwischen Spielern verbreiten, die nie gleichzeitig online sind.
--
-- Nachrichten (eigenes Prefix, nur GUILD):
--   R;<name>                               Bitte um die Bestenliste
--   S;<board>,<owner>,<score>,<lines>,<t>;...  Einträge (board = "spiel:modus")
-- Namen stehen immer in der Nachricht selbst (Vor- und Nachname wie bei GetPlayerFullName),
-- der Absender des Chat-Events wird nicht verwendet.
addonTable.Leaderboard = {}
local Leaderboard = addonTable.Leaderboard

local PREFIX = "LIDLFLUG"
local MAX_MESSAGE_LENGTH = 240
local SEND_INTERVAL = 1.1           -- Addon-Nachrichten werden vom Server gedrosselt
local LOGIN_SYNC_DELAY = 15
local ANSWER_DELAY_MIN = 2
local ANSWER_DELAY_MAX = 6
local ANSWER_COOLDOWN = 30
local MANUAL_SYNC_COOLDOWN = 30
local RELAY_PER_BOARD = 10
local BOARD_VERSION = 2         -- Version 1 speicherte Namen fälschlich als "Vorname-"

local sendQueue = {}
local sendTicker
local answerPending = false
local heardWhileWaiting = {}
local lastAnswerAt = -math.huge
local lastManualSyncAt = -math.huge
local listeners = {}

C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)

-- ---------------------------------------------------------------------------
-- Speicher
-- ---------------------------------------------------------------------------

-- Umbenannte Spiele (alte ID -> neue ID). Gespeicherte Rekorde werden übernommen und
-- Einträge von Gildenmitgliedern mit älterer Addon-Version umgeschrieben.
local RENAMED_GAMES = {
    blockfall = "tetris",
}

local migrated = false

local function MigrateBoardId(boardId)
    local gameId, modeId = boardId:match("^([^:]+):(.+)$")
    local newGameId = gameId and RENAMED_GAMES[gameId]
    if newGameId then
        return newGameId .. ":" .. modeId
    end
    return boardId
end

local function KeepBetter(current, candidate)
    if type(current) ~= "table" then
        return candidate
    end
    if type(candidate) ~= "table" then
        return current
    end
    return (candidate.score or 0) > (current.score or 0) and candidate or current
end

local function GetRenamedBoardIds(boards)
    local renamed = {}
    for boardId in pairs(boards) do
        if type(boardId) == "string" and MigrateBoardId(boardId) ~= boardId then
            table.insert(renamed, boardId)
        end
    end
    return renamed
end

local function MigrateStore(store)
    -- Allererste Blockfall-Version speicherte nur einen Highscore ohne Modi.
    local legacy = store.blockfall
    if type(legacy) == "table" and (legacy.highscore or 0) > 0 then
        store.records["blockfall:normal"] = KeepBetter(store.records["blockfall:normal"],
            { score = legacy.highscore, lines = 0, t = time() })
    end
    store.blockfall = nil

    for _, oldId in ipairs(GetRenamedBoardIds(store.records)) do
        local newId = MigrateBoardId(oldId)
        store.records[newId] = KeepBetter(store.records[newId], store.records[oldId])
        store.records[oldId] = nil
    end

    for _, boards in pairs(store.guildBoards) do
        if type(boards) == "table" then
            for _, oldId in ipairs(GetRenamedBoardIds(boards)) do
                local newId = MigrateBoardId(oldId)
                local target = type(boards[newId]) == "table" and boards[newId] or {}
                if type(boards[oldId]) == "table" then
                    for owner, entry in pairs(boards[oldId]) do
                        target[owner] = KeepBetter(target[owner], entry)
                    end
                end
                boards[newId] = target
                boards[oldId] = nil
            end
        end
    end
end

local function GetStore()
    if type(LidlRouletteDB.flightGames) ~= "table" then
        LidlRouletteDB.flightGames = {}
    end
    local store = LidlRouletteDB.flightGames
    if type(store.records) ~= "table" then
        store.records = {}
    end
    -- Alte Gildenlisten verwerfen. Die eigenen Rekorde bleiben erhalten, die der anderen
    -- kommen beim nächsten Abgleich mit korrekten Namen zurück.
    if type(store.guildBoards) ~= "table" or store.boardVersion ~= BOARD_VERSION then
        store.guildBoards = {}
        store.boardVersion = BOARD_VERSION
    end

    if not migrated then
        migrated = true
        MigrateStore(store)
    end

    return store
end

local function GetPlayerKey()
    return addonTable.GetPlayerFullName()
end

local function GetGuildBoards()
    if not IsInGuild() then
        return nil
    end
    local guildName = GetGuildInfo("player")
    if not guildName then
        return nil
    end

    local guildBoards = GetStore().guildBoards
    if type(guildBoards[guildName]) ~= "table" then
        guildBoards[guildName] = {}
    end
    return guildBoards[guildName]
end

local function BoardId(gameId, modeId)
    return gameId .. ":" .. modeId
end

-- Bestwerte steigen nur, daher gewinnt immer der höhere Wert.
local function StoreEntry(boardId, owner, score, lines, t)
    local boards = GetGuildBoards()
    if not boards then
        return false
    end
    if type(boards[boardId]) ~= "table" then
        boards[boardId] = {}
    end

    local existing = boards[boardId][owner]
    if existing and existing.score >= score then
        return false
    end
    boards[boardId][owner] = { score = score, lines = lines, t = t }
    return true
end

local function NotifyListeners()
    for _, listener in ipairs(listeners) do
        listener()
    end
end

-- ---------------------------------------------------------------------------
-- Senden
-- ---------------------------------------------------------------------------

local function StartSending()
    if sendTicker then
        return
    end
    sendTicker = C_Timer.NewTicker(SEND_INTERVAL, function()
        local message = table.remove(sendQueue, 1)
        if message and IsInGuild() then
            C_ChatInfo.SendAddonMessage(PREFIX, message, "GUILD")
        end
        if #sendQueue == 0 then
            sendTicker:Cancel()
            sendTicker = nil
        end
    end)
end

local function EncodeEntry(boardId, owner, entry)
    return string.format("%s,%s,%d,%d,%d", boardId, owner, entry.score, entry.lines or 0, entry.t or 0)
end

-- Packt mehrere Einträge in möglichst wenige Nachrichten.
local function QueueEntries(encodedEntries)
    local message = "S"
    for _, encoded in ipairs(encodedEntries) do
        if #message + 1 + #encoded > MAX_MESSAGE_LENGTH then
            table.insert(sendQueue, message)
            message = "S"
        end
        message = message .. ";" .. encoded
    end
    if message ~= "S" then
        table.insert(sendQueue, message)
    end
    StartSending()
end

local function GetOwnEncodedEntries()
    local me = GetPlayerKey()
    local encoded = {}
    if not me then
        return encoded
    end
    for boardId, entry in pairs(GetStore().records) do
        table.insert(encoded, EncodeEntry(boardId, me, entry))
    end
    return encoded
end

local function SendOwnRecordsAndRequest()
    if not IsInGuild() then
        return
    end
    -- Eigene Rekorde auch in die Gildenliste übernehmen (z. B. nach Gildenwechsel).
    local me = GetPlayerKey()
    for boardId, entry in pairs(GetStore().records) do
        StoreEntry(boardId, me, entry.score, entry.lines or 0, entry.t or 0)
    end
    QueueEntries(GetOwnEncodedEntries())
    table.insert(sendQueue, "R;" .. me)
    StartSending()
end

local function SendAnswer()
    answerPending = false
    lastAnswerAt = GetTime()

    local candidates = GetOwnEncodedEntries()
    local boards = GetGuildBoards()
    if boards then
        for boardId, board in pairs(boards) do
            local sorted = {}
            for owner, entry in pairs(board) do
                table.insert(sorted, { owner = owner, entry = entry })
            end
            table.sort(sorted, function(a, b)
                return a.entry.score > b.entry.score
            end)
            for index = 1, math.min(RELAY_PER_BOARD, #sorted) do
                local item = sorted[index]
                if item.owner ~= GetPlayerKey() then
                    table.insert(candidates, EncodeEntry(boardId, item.owner, item.entry))
                end
            end
        end
    end

    -- Was ein anderer währenddessen schon geschickt hat, muss nicht noch einmal raus.
    local toSend = {}
    for _, encoded in ipairs(candidates) do
        local boardId, owner, score = strsplit(",", encoded)
        if not heardWhileWaiting[boardId .. "," .. owner .. "," .. score] then
            table.insert(toSend, encoded)
        end
    end
    wipe(heardWhileWaiting)
    QueueEntries(toSend)
end

-- ---------------------------------------------------------------------------
-- Empfangen
-- ---------------------------------------------------------------------------

local function OnRequest()
    if answerPending or GetTime() - lastAnswerAt < ANSWER_COOLDOWN then
        return
    end
    answerPending = true
    wipe(heardWhileWaiting)
    C_Timer.After(ANSWER_DELAY_MIN + math.random() * (ANSWER_DELAY_MAX - ANSWER_DELAY_MIN), SendAnswer)
end

local function OnEntries(payload)
    local me = GetPlayerKey()
    local changed = false
    for encoded in payload:gmatch("[^;]+") do
        local boardId, owner, scoreText, linesText, timeText = strsplit(",", encoded)
        local score, lines, t = tonumber(scoreText), tonumber(linesText), tonumber(timeText)
        if boardId and boardId:match("^%w+:%w+$") and owner and owner ~= "" and owner ~= me
            and score and score > 0 and score % 1 == 0 and lines and lines >= 0 and t then
            boardId = MigrateBoardId(boardId)
            if answerPending then
                heardWhileWaiting[boardId .. "," .. owner .. "," .. score] = true
            end
            if StoreEntry(boardId, owner, score, lines, t) then
                changed = true
            end
        end
    end
    if changed then
        NotifyListeners()
    end
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("CHAT_MSG_ADDON")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", function(_, event, prefix, message, channel)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(LOGIN_SYNC_DELAY, SendOwnRecordsAndRequest)
        return
    end

    if prefix ~= PREFIX or channel ~= "GUILD" or not message then
        return
    end

    if message:sub(1, 2) == "R;" then
        -- Die eigene Anfrage kommt im Gildenkanal auch bei einem selbst an.
        if message:sub(3) ~= GetPlayerKey() then
            OnRequest()
        end
    elseif message:sub(1, 2) == "S;" then
        OnEntries(message:sub(3))
    end
end)

-- ---------------------------------------------------------------------------
-- Schnittstelle
-- ---------------------------------------------------------------------------

-- Gibt zurück, ob es ein neuer persönlicher Rekord ist.
function Leaderboard.SubmitScore(gameId, modeId, score, lines)
    if not score or score <= 0 then
        return false
    end

    local boardId = BoardId(gameId, modeId)
    local records = GetStore().records
    local previous = records[boardId]
    if previous and previous.score >= score then
        return false
    end

    local entry = { score = score, lines = lines or 0, t = time() }
    records[boardId] = entry

    local me = GetPlayerKey()
    if me then
        StoreEntry(boardId, me, entry.score, entry.lines, entry.t)
        if IsInGuild() then
            QueueEntries({ EncodeEntry(boardId, me, entry) })
        end
    end
    NotifyListeners()
    return true
end

function Leaderboard.GetPersonalBest(gameId, modeId)
    local entry = GetStore().records[BoardId(gameId, modeId)]
    return entry and entry.score or 0
end

-- Sortierte Liste: { name, score, lines, isMe }
function Leaderboard.GetEntries(gameId, modeId)
    local boardId = BoardId(gameId, modeId)
    local me = GetPlayerKey()
    local byOwner = {}

    local boards = GetGuildBoards()
    if boards and boards[boardId] then
        for owner, entry in pairs(boards[boardId]) do
            byOwner[owner] = entry
        end
    end
    local own = GetStore().records[boardId]
    if me and own and (not byOwner[me] or byOwner[me].score < own.score) then
        byOwner[me] = own
    end

    local entries = {}
    for owner, entry in pairs(byOwner) do
        table.insert(entries, {
            name = owner,
            score = entry.score,
            lines = entry.lines or 0,
            isMe = owner == me,
        })
    end
    table.sort(entries, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.name < b.name
    end)
    return entries
end

function Leaderboard.GetGuildName()
    if not IsInGuild() then
        return nil
    end
    return (GetGuildInfo("player"))
end

-- Gibt false zurück, wenn gerade erst aktualisiert wurde.
function Leaderboard.RequestSync()
    if not IsInGuild() or GetTime() - lastManualSyncAt < MANUAL_SYNC_COOLDOWN then
        return false
    end
    lastManualSyncAt = GetTime()
    SendOwnRecordsAndRequest()
    return true
end

function Leaderboard.RegisterListener(listener)
    table.insert(listeners, listener)
end
