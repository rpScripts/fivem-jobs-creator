-- Markers, targets, blips and NPCs for every job. The client only shows things; every action is a request the server
-- checks again.
Jobs = {} -- name → job, as sent by the server
Current = nil -- the player's own job: { name, grade, onDuty }
Open = {} -- zone type → function(job, location, back): what happens when the player uses the zone

local spots = {} -- every place a zone can be used at
local nearby = {} -- marker spots within drawing distance
local blips, peds, targets = {}, {}, {}

function notify(message)
    lib.notify({ description = message })
end

RegisterNetEvent('rps_jobs:notify', notify)

function vec(c)
    return vector3(c.x + 0.0, c.y + 0.0, c.z + 0.0)
end

-- ── the player's own job ─────────────────────────────────────────────────────────────────────────────────────

local core = nil

local function readJob()
    if GetResourceState('qbx_core') == 'started' then
        local job = (exports['qbx_core']:GetPlayerData() or {}).job
        return job and { name = job.name, grade = job.grade.level, onDuty = job.onduty } or nil
    elseif GetResourceState('qb-core') == 'started' then
        core = core or exports['qb-core']:GetCoreObject()
        local job = (core.Functions.GetPlayerData() or {}).job
        return job and { name = job.name, grade = job.grade.level, onDuty = job.onduty } or nil
    elseif GetResourceState('es_extended') == 'started' then
        core = core or exports['es_extended']:getSharedObject()
        local job = (core.GetPlayerData() or {}).job
        return job and { name = job.name, grade = job.grade, onDuty = job.onDuty ~= false } or nil
    end
end

-- Public zones (shops, teleports …) for everyone, the rest for members with the grade.
function canUse(job, location)
    if location.access == 'public' then return true end
    return Current ~= nil and Current.name == job.name and Current.grade >= location.requiredGrade
end

function isMember(job, onDuty)
    return Current ~= nil and Current.name == job.name and (not onDuty or Current.onDuty)
end

local function use(spot)
    local open = Open[spot.location.type]
    if open then CreateThread(function() open(spot.job, spot.location, spot.back) end) end
end

-- ── building the spots ───────────────────────────────────────────────────────────────────────────────────────

-- The target resource the job asks for, the other one when only that runs, or nil: then it gets markers.
local function targetFor(job)
    if not job.interaction or job.interaction == 'marker' then return nil end
    if GetResourceState(job.interaction) == 'started' then return job.interaction end
    local other = job.interaction == 'ox_target' and 'qb-target' or 'ox_target'
    return GetResourceState(other) == 'started' and other or nil
end

local function addTarget(resource, spot)
    local job, location = spot.job, spot.location
    local radius = location.radius or Config.InteractDistance
    local option = {
        label = location.label,
        icon = 'fa-solid fa-circle-dot',
        canInteract = function() return canUse(job, location) end,
    }
    if resource == 'ox_target' then
        option.onSelect = function() use(spot) end
        local id = exports['ox_target']:addSphereZone({ coords = vec(spot.coords), radius = radius, options = { option } })
        targets[#targets + 1] = function() exports['ox_target']:removeZone(id) end
    else
        option.action = function() use(spot) end
        local name = ('rps_%s_%d%s'):format(job.name, location.id, spot.back and '_back' or '')
        exports['qb-target']:AddCircleZone(name, vec(spot.coords), radius, { name = name, useZ = true }, { options = { option }, distance = math.max(2.5, radius) })
        targets[#targets + 1] = function() exports['qb-target']:RemoveZone(name) end
    end
end

local function clear()
    for _, remove in ipairs(targets) do remove() end
    for _, blip in pairs(blips) do RemoveBlip(blip) end
    for _, ped in pairs(peds) do
        if DoesEntityExist(ped) then DeleteEntity(ped) end
    end
    spots, nearby, blips, peds, targets = {}, {}, {}, {}, {}
end

local function build()
    clear()
    for _, job in pairs(Jobs) do
        local target = targetFor(job)
        local function add(location, coords, back)
            local spot = { job = job, location = location, coords = coords, back = back, target = target ~= nil }
            spots[#spots + 1] = spot
            if target then addTarget(target, spot) end
        end
        for _, location in ipairs(job.locations) do
            add(location, location.coords, false)
            if location.twoWay then add(location, location.destination, true) end
        end
    end
end

local changes = 0
Changed = {} -- functions that run after the jobs changed

local function changed()
    build()
    for _, handler in ipairs(Changed) do handler() end
end

RegisterNetEvent('rps_jobs:jobs', function(serial, jobs)
    if serial < changes then return TriggerServerEvent('rps_jobs:request') end -- overtaken by a newer change
    changes, Jobs = serial, jobs
    changed()
end)

RegisterNetEvent('rps_jobs:job', function(serial, name, job)
    changes = serial
    Jobs[name] = job
    changed()
end)

CreateThread(function() TriggerServerEvent('rps_jobs:request') end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then clear() end
end)

-- ── blips and NPCs ───────────────────────────────────────────────────────────────────────────────────────────

local function updateBlips()
    for _, spot in ipairs(spots) do
        local location = spot.location
        if location.blip and not spot.back then
            local visible = location.access == 'public' or isMember(spot.job)
            if visible and not blips[spot] then
                local c = vec(location.coords)
                local blip = AddBlipForCoord(c.x, c.y, c.z)
                SetBlipSprite(blip, location.blip.sprite)
                SetBlipColour(blip, location.blip.color)
                SetBlipAsShortRange(blip, true)
                BeginTextCommandSetBlipName('STRING')
                AddTextComponentSubstringPlayerName(location.label)
                EndTextCommandSetBlipName(blip)
                blips[spot] = blip
            elseif not visible and blips[spot] then
                RemoveBlip(blips[spot])
                blips[spot] = nil
            end
        end
    end
end

-- False when the game doesn't have the model or it takes longer than five seconds.
function loadModel(model)
    if not IsModelInCdimage(model) then return false end
    RequestModel(model)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(model) do
        if GetGameTimer() > deadline then return false end
        Wait(50)
    end
    return true
end

-- Local NPCs, frozen and invincible.
local function spawnPed(location)
    local model = GetHashKey(location.ped.model)
    if not loadModel(model) then return nil end
    local c = vec(location.coords)
    local ped = CreatePed(4, model, c.x, c.y, c.z - 1.0, location.coords.heading + 0.0, false, true)
    SetModelAsNoLongerNeeded(model)
    if ped == 0 then return nil end
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    return ped
end

local function updatePeds(position)
    for _, spot in ipairs(spots) do
        if spot.location.ped and not spot.back then
            local near = #(position - vec(spot.coords)) < Config.PedDistance
            if near and peds[spot] == nil then
                local current = peds
                local ped = spawnPed(spot.location) or false -- false: don't try a missing model twice a second
                if current == peds then peds[spot] = ped elseif ped then DeleteEntity(ped) end -- rebuilt while loading
            elseif not near and peds[spot] ~= nil then
                if peds[spot] then DeleteEntity(peds[spot]) end
                peds[spot] = nil
            end
        end
    end
end

-- ── markers ──────────────────────────────────────────────────────────────────────────────────────────────────

local prompt = nil -- text shown right now

local function showPrompt(text)
    if text == prompt then return end
    prompt = text
    if text then lib.showTextUI(text) else lib.hideTextUI() end
end

local function hexColor(color)
    return tonumber(color:sub(2, 3), 16), tonumber(color:sub(4, 5), 16), tonumber(color:sub(6, 7), 16)
end

function drawMarker(location, coords)
    local marker = location.marker
    local r, g, b = 255, 255, 255
    if marker then r, g, b = hexColor(marker.color) end
    local c = vec(coords)
    DrawMarker(marker and marker.type or 2, c.x, c.y, c.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.3, 0.3, 0.3, r, g, b, 160, false, true, 2, false, nil, nil, false)
end

-- Twice a second: own job, blips, NPCs and which markers are close.
CreateThread(function()
    while true do
        Current = readJob()
        local position = GetEntityCoords(PlayerPedId())
        updateBlips()
        updatePeds(position)
        local close = {}
        for _, spot in ipairs(spots) do
            if not spot.target and canUse(spot.job, spot.location) then
                local reach = math.max(Config.DrawDistance, (spot.location.radius or Config.InteractDistance) + 5.0)
                if #(position - vec(spot.coords)) < reach then close[#close + 1] = spot end
            end
        end
        nearby = close
        Wait(500)
    end
end)

-- Every frame, but only while a marker is close.
CreateThread(function()
    while true do
        local text = nil
        if #nearby > 0 and not IsPauseMenuActive() and not IsNuiFocused() then
            local position = GetEntityCoords(PlayerPedId())
            for _, spot in ipairs(nearby) do
                if not spot.location.ped or spot.back then drawMarker(spot.location, spot.coords) end
                if not text and #(position - vec(spot.coords)) < (spot.location.radius or Config.InteractDistance) then
                    text = T('prompt', spot.location.label)
                    if IsControlJustReleased(0, 38) then use(spot) end
                end
            end
        end
        showPrompt(text)
        Wait(#nearby > 0 and 0 or 250)
    end
end)
