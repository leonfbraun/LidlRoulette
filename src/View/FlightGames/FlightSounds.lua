local addonName, addonTable = ...

-- Gemeinsame Soundeffekte für die Flugspiele. Jeder Effekt nennt SOUNDKIT-Namen in
-- Wunschreihenfolge plus eine feste Sound-Kit-ID als Rückfall. Fehlt ein Name im aktuellen
-- Client, wird einfach der nächste genommen - so wirft PlaySound nie einen Fehler.
local FlightSounds = {}
addonTable.FlightSounds = FlightSounds

local MEDIA = "Interface\\AddOns\\LidlRoulette\\src\\Media\\Sounds\\"
local MIN_REPEAT_SECONDS = 0.04  -- gleicher Effekt mehrfach im selben Moment klingt nur matschig

local EFFECTS = {
    -- Allgemein
    start = { kits = { "UI_BATTLEGROUND_COUNTDOWN_FINISHED" }, id = 25478 },
    pause = { kits = { "IG_MAINMENU_OPEN" }, id = 850 },
    resume = { kits = { "IG_MAINMENU_CLOSE" }, id = 851 },
    countdown = { kits = { "UI_BATTLEGROUND_COUNTDOWN_TIMER" }, id = 25477 },
    timeUp = { kits = { "ALARM_CLOCK_WARNING_3" }, id = 12889 },
    gameOver = { kits = { "IG_QUEST_FAILED" }, id = 847 },
    roundEnd = { kits = { "IG_QUEST_LIST_COMPLETE" }, id = 878 },
    win = { kits = { "UI_WORLDQUEST_COMPLETE", "LFG_REWARDS" }, id = 878 },
    record = { kits = { "UI_LEGENDARY_LOOT_TOAST", "UI_EPICLOOT_TOAST" }, id = 888 },
    levelUp = { kits = { "LEVELUPSOUND" }, id = 888 },
    coin = { kits = { "LOOT_WINDOW_COIN_SOUND" }, id = 120 },
    chime = { kits = { "UI_BNET_TOAST" }, id = 18019 },
    hit = { file = MEDIA .. "OSU\\OsuHitSound.ogg" },
    tick = { kits = { "U_CHAT_SCROLL_BUTTON" }, id = 1115 },

    -- Tetris
    rotate = { kits = { "U_CHAT_SCROLL_BUTTON" }, id = 1115 },
    hardDrop = { kits = { "IG_BACKPACK_CLOSE" }, id = 863 },
    hold = { kits = { "IG_BACKPACK_OPEN" }, id = 862 },
    multiClear = { kits = { "IG_QUEST_LIST_COMPLETE" }, id = 878 },
    tetris = { kits = { "UI_WORLDQUEST_COMPLETE", "LFG_REWARDS" }, id = 878 },

    -- Gnome-Jump
    -- Feder: federndes "Bwoing" des Karten-Pings statt Minimap-Klick
    spring = { kits = { "MAP_PING" }, id = 3175 },
    -- Brechende Plattform: dumpfer, abfallender Ton (wie Ziel verloren) statt Papierreißen
    platformBreak = { kits = { "INTERFACE_SOUND_LOST_TARGET_UNIT" }, id = 684 },
    -- Wolke verpufft: kurzes "Plopp"
    platformVanish = { file = MEDIA .. "Popups\\Popup2.ogg" },

    -- Edelstein-Rausch
    select = { kits = { "U_CHAT_SCROLL_BUTTON" }, id = 1115 },
    swapFail = { kits = { "IG_PLAYER_INVITE_DECLINE" }, id = 882 },
    specialCreated = { kits = { "LOOT_WINDOW_COIN_SOUND" }, id = 120 },
    specialTriggered = { kits = { "LFG_REWARDS" }, id = 17316 },
    superCombo = { kits = { "UI_EPICLOOT_TOAST", "UI_LEGENDARY_LOOT_TOAST" }, id = 888 },
    shuffle = { kits = { "IG_SPELLBOOK_OPEN" }, id = 829 },

    -- Solitaire
    cardDraw = { kits = { "IG_ABILITY_PAGE_TURN" }, id = 836 },
    cardPlace = { kits = { "IG_CHARACTER_INFO_TAB" }, id = 841 },
    cardFlip = { kits = { "IG_ABILITY_PAGE_TURN" }, id = 836 },
    cardFoundation = { kits = { "LOOT_WINDOW_COIN_SOUND" }, id = 120 },
    deckRecycle = { kits = { "IG_SPELLBOOK_OPEN" }, id = 829 },
}

local lastPlayed = {}

local function ResolveKit(effect)
    if effect.resolved == nil then
        effect.resolved = false
        if SOUNDKIT then
            for _, name in ipairs(effect.kits) do
                if SOUNDKIT[name] then
                    effect.resolved = SOUNDKIT[name]
                    break
                end
            end
        end
        if not effect.resolved and effect.id then
            effect.resolved = effect.id
        end
    end
    return effect.resolved
end

function FlightSounds.Play(name)
    local effect = EFFECTS[name]
    if not effect then
        return
    end

    local now = GetTime()
    if lastPlayed[name] and now - lastPlayed[name] < MIN_REPEAT_SECONDS then
        return
    end
    lastPlayed[name] = now

    if effect.file then
        PlaySoundFile(effect.file, "SFX")
        return
    end
    local kit = ResolveKit(effect)
    if kit then
        PlaySound(kit, "SFX")
    end
end
