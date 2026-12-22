-- The menu (web/) and placing zones in the world. The menu keeps its draft while the player walks around to place
-- something; nothing is stored before the server accepted a save.
local isOpen = false
local placing = false

local function show(visible)
    isOpen = visible
    SetNuiFocus(visible, visible)
    SendNUIMessage({ action = visible and 'show' or 'hide' })
end

local function openEditor()
    if placing then return end
    local data = lib.callback.await('rps_jobs:admin:open', false)
    if not data or data.denied then return notify(T('no_permission', Config.Command)) end
    if data.starting then return notify(T('starting')) end
    data.schema, data.locale, data.language, data.edition = Schema, Locale, Config.Locale, Edition
    SendNUIMessage({ action = 'load', data = data })
    show(true)
end

RegisterNetEvent('rps_jobs:open', openEditor)

RegisterNUICallback('close', function(_, cb)
    show(false)
    cb({})
end)

-- Requests the menu may pass on to the server.
Requests = { save = true, remove = true, join = true }

RegisterNUICallback('server', function(data, cb)
    if not Requests[data.name] then return cb({ message = T('failed') }) end
    cb(lib.callback.await('rps_jobs:admin:' .. data.name, false, table.unpack(data.args or {}, 1, data.count or 0)) or { message = T('failed') })
end)

-- ── the world for the menu ───────────────────────────────────────────────────────────────────────────────────

local function round(value)
    return math.floor(value * 100 + 0.5) / 100
end

local function toCoords(position, heading)
    return { x = round(position.x), y = round(position.y), z = round(position.z), heading = round(heading % 360) }
end

RegisterNUICallback('position', function(_, cb)
    local ped = PlayerPedId()
    cb(toCoords(GetEntityCoords(ped), GetEntityHeading(ped)))
end)

RegisterNUICallback('clothes', function(_, cb)
    local ped = PlayerPedId()
    local model = GetEntityModel(ped)
    if model ~= GetHashKey('mp_m_freemode_01') and model ~= GetHashKey('mp_f_freemode_01') then return cb({ message = T('freemode_only') }) end
    cb({ clothes = readClothes(ped), body = model == GetHashKey('mp_m_freemode_01') and 'male' or 'female' })
end)

RegisterNUICallback('goto', function(c, cb)
    if type(c.x) == 'number' and type(c.y) == 'number' and type(c.z) == 'number' then
        lib.callback('rps_jobs:admin:goto', false, function() end, c.x, c.y, c.z, c.heading)
    end
    cb({})
end)

-- Which of the given models the game doesn't know (typos in vehicle and NPC names).
RegisterNUICallback('models', function(names, cb)
    local missing = {}
    for _, name in ipairs(names) do
        if type(name) == 'string' and not IsModelInCdimage(GetHashKey(name)) then missing[#missing + 1] = name end
    end
    cb({ missing = missing })
end)

-- ── placing: aim, turn, confirm ──────────────────────────────────────────────────────────────────────────────

-- The point the camera looks at, at most `distance` metres away.
local function aimedPoint(distance)
    local from = GetGameplayCamCoord()
    local rotation = GetGameplayCamRot(2)
    local pitch, yaw = math.rad(rotation.x), math.rad(rotation.z)
    local direction = vector3(-math.sin(yaw) * math.abs(math.cos(pitch)), math.cos(yaw) * math.abs(math.cos(pitch)), math.sin(pitch))
    local to = from + direction * distance
    local ray = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1 + 16, PlayerPedId(), 4)
    local _, hit, point = GetShapeTestResult(ray)
    return (hit == 1 or hit == true) and point or nil
end

-- A see-through vehicle or NPC at the aimed point, so size and direction are visible. Nil when there is no such model.
local function createGhost(kind, name)
    local model = name and name ~= '' and GetHashKey(name)
    if not model or not loadModel(model) then return nil end
    local c = GetEntityCoords(PlayerPedId())
    local entity = kind == 'vehicle' and CreateVehicle(model, c.x, c.y, c.z, 0.0, false, false) or CreatePed(4, model, c.x, c.y, c.z, 0.0, false, true)
    SetModelAsNoLongerNeeded(model)
    if entity == 0 then return nil end
    SetEntityAlpha(entity, 170, false)
    SetEntityCollision(entity, false, false)
    FreezeEntityPosition(entity, true)
    return entity
end

-- data: kind ('zone' | 'vehicle' | 'ped'), model, marker, heading. Answers { coords } or {} when cancelled.
local function place(data)
    local ghost = data.kind ~= 'zone' and createGhost(data.kind, data.model) or nil
    local heading = tonumber(data.heading) or GetEntityHeading(PlayerPedId())
    lib.showTextUI(T('place_help'))
    local result = nil
    local ready = GetGameTimer() + 250 -- the click on the menu's button must not place anything yet
    while not result do
        Wait(0)
        -- attack, aim, weapon wheel: the mouse belongs to placing now
        for _, control in ipairs({ 14, 15, 16, 17, 24, 25, 37, 140, 141, 142, 257 }) do DisableControlAction(0, control, true) end
        if IsDisabledControlPressed(0, 15) then heading = (heading + 5.0) % 360 end -- wheel up
        if IsDisabledControlPressed(0, 14) then heading = (heading - 5.0) % 360 end -- wheel down
        local point = aimedPoint(60.0)
        if point then
            -- Zones and NPCs are stored at waist height, like the position of a standing player.
            local height = data.kind == 'vehicle' and 0.5 or 1.0
            local at = vector3(point.x, point.y, point.z + height)
            if ghost then
                SetEntityCoordsNoOffset(ghost, at.x, at.y, at.z, false, false, false)
                SetEntityHeading(ghost, heading + 0.0)
            else
                drawMarker({ marker = data.marker }, at)
            end
            if GetGameTimer() > ready and (IsDisabledControlJustReleased(0, 24) or IsControlJustReleased(0, 38)) then result = { coords = toCoords(at, heading) } end
        end
        if IsControlJustReleased(0, 177) or IsEntityDead(PlayerPedId()) then result = {} end -- Backspace
    end
    if ghost then DeleteEntity(ghost) end
    lib.hideTextUI()
    return result
end

RegisterNUICallback('place', function(data, cb)
    if placing then return cb({}) end
    placing = true
    show(false)
    local ok, result = pcall(place, data)
    placing = false
    show(true)
    if not ok then print(result) end
    cb(ok and result or {})
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and isOpen then SetNuiFocus(false, false) end
end)
