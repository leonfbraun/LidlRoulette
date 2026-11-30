local addonName, addonTable = ...

addonTable.Flight = {}
local Flight = addonTable.Flight

local CHECK_INTERVAL = 0.5
-- Ladebildschirme oder kurze Aussetzer melden kurz "nicht auf Flugroute". Erst wenn der Spieler
-- so lange am Boden ist, gilt der Flug als beendet.
local LANDING_GRACE_SECONDS = 1.5

local onTaxi = false
local lastSeenOnTaxi = 0

local function Check()
    local isOnTaxi = UnitOnTaxi("player") and true or false
    local now = GetTime()

    if isOnTaxi then
        lastSeenOnTaxi = now
        if not onTaxi then
            onTaxi = true
            addonTable.FlightHubUi.OnFlightStarted()
        end
        return
    end

    if onTaxi and now - lastSeenOnTaxi >= LANDING_GRACE_SECONDS then
        onTaxi = false
        addonTable.FlightHubUi.OnFlightEnded()
    end
end

function Flight.IsOnTaxi()
    return onTaxi
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_CONTROL_LOST")
frame:RegisterEvent("PLAYER_CONTROL_GAINED")
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        C_Timer.NewTicker(CHECK_INTERVAL, Check)
    end
    Check()
    -- UnitOnTaxi wird beim Abheben teils erst kurz nach PLAYER_CONTROL_LOST wahr.
    C_Timer.After(0.3, Check)
end)
