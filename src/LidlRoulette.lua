local addonName, addonTable = ...

addonTable.PREFIX = "LIDL_ROULETTE"
addonTable.VERSION = "0.1.0"
addonTable.ProcessedEvents = {}

addonTable.patternKnockout = DUEL_WINNER_KNOCKOUT:gsub("%%[%d]+%$s", "(.+)"):gsub("%%s", "(.+)")
addonTable.patternRetreat = DUEL_WINNER_RETREAT:gsub("%%[%d]+%$s", "(.+)"):gsub("%%s", "(.+)")

local function EnsureSavedSettings()
    if type(LidlRouletteDB) ~= "table" then
        LidlRouletteDB = {}
    end

    if type(LidlRouletteDB.settings) ~= "table" then
        LidlRouletteDB.settings = {}
    end

    if LidlRouletteDB.settings.isRouletteEnabled == nil then
        LidlRouletteDB.settings.isRouletteEnabled = true
    end

    if LidlRouletteDB.settings.areClankerChallengesEnabled == nil then
        LidlRouletteDB.settings.areClankerChallengesEnabled = true
    end

    if LidlRouletteDB.settings.areMusicChallengesEnabled == nil then
        LidlRouletteDB.settings.areMusicChallengesEnabled = true
    end

    if LidlRouletteDB.settings.areFlightGamesEnabled == nil then
        LidlRouletteDB.settings.areFlightGamesEnabled = true
    end
end

EnsureSavedSettings()

local function GetPlayerFullName()
    local firstName, secondName = UnitName("player")
    if secondName then
        return firstName .. " " .. secondName
    end

    return firstName
end

addonTable.GetPlayerFullName = GetPlayerFullName

function addonTable:GetTaxSilver(playerLevel)
    playerLevel = playerLevel or UnitLevel("player") or 1
    -- Aufrunden, da die Kommunikation nur ganze Beträge akzeptiert und 0 als "nicht besteuert" gilt.
    local baseTax = math.ceil(playerLevel * 0.75)
    if playerLevel <= 20 then
        return baseTax
    end

    -- Ab Level 50 mindestens 1 Gold, danach 2 Silber pro weiterem Level.
    if playerLevel >= 50 then
        return 100 + 2 * (playerLevel - 50)
    end

    return baseTax + 10 * math.ceil((playerLevel - 20) / 10)
end

local savedVariablesFrame = CreateFrame("Frame")
savedVariablesFrame:RegisterEvent("ADDON_LOADED")
savedVariablesFrame:SetScript("OnEvent", function(self, _, loadedAddonName)
    if loadedAddonName == addonName then
        EnsureSavedSettings()
        self:UnregisterEvent("ADDON_LOADED")
    end
end)

function addonTable:Initialize()
    if not self.Communication:Initialize() then
        return
    end
    self.Events:RegisterCommunicationEvents()
    self.ChallengeRouletteUi:Initialize()
    self.AnnouncementUi:Initialize()
    self:InitializeHalfXpTracking()
    self.isInitialized = true
    self:PrintHelp()

end

-- creates a unique event ID based on the player's name, current timestamp, and a random number
function addonTable:CreateEventID()
    local fullName = GetPlayerFullName()
    local timestamp = time()
    local randomNumber = math.random(100000, 999999)

    return string.format("%s-%d-%d", fullName, timestamp, randomNumber)
end

function addonTable:OnLocalLevelUp(playerLevel)
    local fullName = GetPlayerFullName()

    local eventID = self:CreateEventID()
    local challengeID
    if LidlRouletteDB.settings.isRouletteEnabled == true then
        challengeID = self.Roulette.Roll()
    end

    print("|cff2674cc[L|cffff0000i|rDL Roulette]|r " .. fullName ..
        " ist jetzt Level " .. tostring(playerLevel) .. "!")
    if challengeID then
        self.ChallengeRouletteUi:ShowChallenge(fullName, playerLevel, challengeID, "levelup")
    end

    self.ProcessedEvents[eventID] = true
    
    C_Timer.After(3, function() 
        local command = "LEVELUP"
        self.Communication.SendMessage(command, fullName, playerLevel, challengeID, eventID)
    end)
end

-- Gibt true zurück, wenn der Spieler mindestens die Hälfte der XP des aktuellen Levels hat.
local function IsPastHalfXp()
    if IsPlayerAtEffectiveMaxLevel and IsPlayerAtEffectiveMaxLevel() then
        return false
    end

    local currentXp = UnitXP("player") or 0
    local maxXp = UnitXPMax("player") or 0
    if maxXp <= 0 then
        return false
    end

    return currentXp * 2 >= maxXp
end

-- Beim Login: Ist die Hälfte bereits erreicht, gilt das Halbzeit-Event für dieses Level als erledigt,
-- damit nach einem Reload/Login nicht nachträglich eine Challenge gerollt wird.
function addonTable:InitializeHalfXpTracking()
    if IsPastHalfXp() then
        LidlRouletteDB.halfXpLevel = UnitLevel("player")
    end
end

function addonTable:CheckHalfXp()
    if not self.isInitialized then
        return
    end

    local playerLevel = UnitLevel("player") or 1
    if LidlRouletteDB.halfXpLevel == playerLevel or not IsPastHalfXp() then
        return
    end

    LidlRouletteDB.halfXpLevel = playerLevel
    self:OnLocalHalfXp(playerLevel)
end

function addonTable:OnLocalHalfXp(playerLevel)
    local fullName = GetPlayerFullName()

    local eventID = self:CreateEventID()
    local challengeID
    if LidlRouletteDB.settings.isRouletteEnabled == true then
        challengeID = self.Roulette.Roll("halfxp")
    end

    print("|cff2674cc[L|cffff0000i|rDL Roulette]|r " .. fullName ..
        " hat die Hälfte von Level " .. tostring(playerLevel) .. " geschafft!")
    if challengeID then
        self.ChallengeRouletteUi:ShowChallenge(fullName, playerLevel, challengeID, "halfxp")
    end

    self.ProcessedEvents[eventID] = true

    C_Timer.After(3, function()
        self.Communication.SendMessage("HALFXP", fullName, playerLevel, challengeID, eventID)
    end)
end

function addonTable:OnLocalDeath()
    local fullName = GetPlayerFullName()

    local playerLevel = UnitLevel("player") or 1

    local eventID = self:CreateEventID()
    local challengeID
    if LidlRouletteDB.settings.isRouletteEnabled == true then
        challengeID = self.Roulette.Roll("death")
    end

    if challengeID then
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r " .. fullName .. " ist mit Level " .. tostring(playerLevel) .. " gestorben.")
        self.ChallengeRouletteUi:ShowChallenge(fullName, playerLevel, challengeID, "death")
    end

    self.ProcessedEvents[eventID] = true
    
    C_Timer.After(3, function() 
        local command = "DEATH"
        self.Communication.SendMessage(command, fullName, playerLevel, challengeID, eventID)
    end)
    
end

function addonTable:OnLocalDuelLoss(winnerName, loserName) 
    local playerLevel = UnitLevel("player") or 1

    local eventID = self:CreateEventID()
    local challengeID
    if LidlRouletteDB.settings.isRouletteEnabled == true then
        challengeID = self.Roulette.Roll("duel")
    end

    print("|cff2674cc[L|cffff0000i|rDL Roulette]|r " .. winnerName ..
        " hat dich im Duell besiegt!")
    if challengeID then
        self.ChallengeRouletteUi:ShowChallenge(loserName, playerLevel, challengeID, "duel")
    end

    self.ProcessedEvents[eventID] = true
    
    C_Timer.After(3, function() 
        local command = "DUEL"
        self.Communication.SendMessage(command, loserName, playerLevel, challengeID, eventID, winnerName)
    end)
end

function addonTable:OnLocalTimerEvent(challengeID, command, comboHighScore, challengeSong, targetScore, taxSilver)
    local fullName = GetPlayerFullName()
    local playerLevel = UnitLevel("player") or 1
    local eventID = self:CreateEventID()

    self.ProcessedEvents[eventID] = true
    self.AnnouncementUi:ShowAnnouncement(fullName, nil, playerLevel, challengeID, command, comboHighScore, challengeSong, targetScore, taxSilver)
    self.Communication.SendMessage(command, fullName, playerLevel, challengeID, eventID, nil, comboHighScore, challengeSong, targetScore, taxSilver)
end

function addonTable:OnRemoteEventRecieved(playerName, level, challengeID, eventID, challengerName, command, comboHighScore, challengeSong, targetScore, taxSilver)
    if self.ProcessedEvents[eventID] then
        return
    end

    self.ProcessedEvents[eventID] = true

    self.AnnouncementUi:ShowAnnouncement(playerName, challengerName, level, challengeID, command, comboHighScore, challengeSong, targetScore, taxSilver)
end


function addonTable.handleDuelResult(message)
    local fullName = GetPlayerFullName()

    local winner, loser = message:match(addonTable.patternKnockout)

    if winner and loser then
        if winner == fullName then
            print("Duell-Ergebnis: Du hast GEWONNEN gegen " .. loser .. "!")
        elseif loser == fullName then
            addonTable:OnLocalDuelLoss(winner, loser)
        end
        return
    end

    local fleer, pursuer = message:match(addonTable.patternRetreat)

    if fleer and pursuer then
        if pursuer == fullName then
            print("Duell-Ergebnis: Du hast GEWONNEN, weil " .. fleer .. " abgehauen ist!")
        elseif fleer == fullName then
            addonTable:OnLocalDuelLoss(pursuer, fleer)
        end
        return
    end
end

-- shows optional help message when the addon is loaded
function addonTable:PrintHelp()
    print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Addon geladen. Version: " .. self.VERSION)
    print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Verfügbare Befehle:")
    -- print("|cff2674cc/lidl test|r - Zeigt eine Test-Challenge an.")
    -- print("|cff2674cc/lidl test1|r - Zeigt eine Test-Meldung an.")
    -- print("|cff2674cc/lidl challenge <ID>|r - Zeigt eine bestimmte Challenge zum Testen an.")
    -- print("|cff2674cc/lidl challenges|r - Listet alle verfügbaren Challenges auf.")
    print("|cff2674cc/lidl steuer|r - Zeigt deine Steuern in Silber an.")
    print("|cff2674cc/lidl flug|r - Öffnet die Kaufland Flugspiele (am Boden zum Testen).")
end

SLASH_LEVELROULETTE1 = "/lidl"

SlashCmdList["LEVELROULETTE"] = function(message)
    message = string.lower(message or "")

    if message == "test" then
        local level = UnitLevel("player") or 1
        addonTable:OnLocalLevelUp(level)
        return
    end

    if message == "testhalb" then
        local level = UnitLevel("player") or 1
        addonTable:OnLocalHalfXp(level)
        return
    end

    if message == "test1" then
        local fullName = GetPlayerFullName()
        local level = UnitLevel("player") or 1
        local challengeID
        if LidlRouletteDB.settings.isRouletteEnabled == true then
            challengeID = addonTable.Roulette.Roll()
        end
        local challengeMessage = challengeID and (" und Challenge-ID " .. tostring(challengeID)) or ""
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Test-Meldung für " .. fullName .. " mit Level " .. tostring(level) .. challengeMessage)

        addonTable.AnnouncementUi:ShowAnnouncement(fullName, nil, level, challengeID, "LEVELUP")
        return
    end

    if message == "challenges" then
        for id, challenge in ipairs(addonTable.Challenges) do
            print("|cff2674cc" .. tostring(id) .. ".|r " .. challenge.title)
        end
        return
    end

    if message == "flug" then
        addonTable.FlightHubUi.ToggleTest()
        return
    end

    if message == "steuer" then
        local taxSilver = addonTable:GetTaxSilver()
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Deine Steuern betragen " .. tostring(taxSilver) .. " Silber.")
        return
    end

    local challengeID = message:match("^challenge%s+(%d+)$")
    if challengeID then
        challengeID = tonumber(challengeID)
        local challenge = addonTable.Roulette.GetChallenge(challengeID)
        if not challenge then
            print("|cffff0000[Lidl Roulette]|r Unbekannte Challenge-ID: " .. tostring(challengeID))
            return
        end

        local fullName = GetPlayerFullName()
        local level = UnitLevel("player") or 1
        addonTable.ChallengeRouletteUi:ShowChallenge(fullName, level, challengeID, "test")
        return
    elseif message:match("^challenge") then
        print("|cff2674cc[L|cffff0000i|rDL Roulette]|r Verwendung: /lidl challenge <ID>")
        return
    end

    addonTable:PrintHelp()
end