-- Helpers every server file uses.

function log(message, ...)
    print(('[%s] %s'):format(GetCurrentResourceName(), select('#', ...) > 0 and message:format(...) or message))
end

-- Text a player typed or named themselves with, before others see it: without the game's formatting codes (~r~,
-- ~INPUT_CONTEXT~), control characters and the brackets of Markdown links and images, which ox_lib would load.
function plain(text)
    return (text:gsub('~[^~]*~', ''):gsub('[%c~<>%[%]`]', ''):gsub('%s+', ' '))
end

function notify(source, message)
    TriggerClientEvent('rps_jobs:notify', source, message)
end

-- Cooldowns follow the person (license), not the server id: reconnecting or switching characters doesn't reset them.
function playerKey(source)
    return GetPlayerIdentifierByType(source, 'license') or ('id:%d'):format(source)
end

local recent = {}

-- True when the player's last request of this kind came less than `ms` ago.
function tooFast(source, kind, ms)
    local now = GetGameTimer()
    recent[source] = recent[source] or {}
    local last = recent[source][kind]
    if last and now - last < ms then return true end
    recent[source][kind] = now
    return false
end

-- A whole number from 1 to max sent by a client, or nil.
function wholeNumber(value, max)
    if type(value) ~= 'number' or value ~= value or value < 1 or value > max or value % 1 ~= 0 then return nil end
    return math.floor(value)
end

-- Per-player state (timers, cuffs, the job vehicle) ends when the player leaves or unloads their character.
local leaving = {}
function onLeave(handler)
    leaving[#leaving + 1] = handler
end

local function leave(source)
    for _, handler in ipairs(leaving) do handler(source) end
end

AddEventHandler('playerDropped', function() leave(source) end)
AddEventHandler('QBCore:Server:OnPlayerUnload', function(player) leave(player) end)
AddEventHandler('esx:playerLogout', function(player) leave(player) end)

onLeave(function(source) recent[source] = nil end)

-- The player's position as the server knows it, never one the client claims.
function isNear(source, c, radius)
    local ped = GetPlayerPed(source)
    if ped == 0 then return false end
    return #(GetEntityCoords(ped) - vector3(c.x, c.y, c.z)) <= (radius or Config.InteractDistance) + 2.0
end
