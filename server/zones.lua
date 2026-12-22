-- Duty, stash, garage and wardrobe.

-- Every request from a zone goes through here: the job and zone exist, the player stands at it (`at`: another point of
-- the zone), and for zones of the job they have the job, the grade and are on duty. Returns the job, the zone and the
-- player's own job, or nil.
function checkLocation(source, name, id, kind, at)
    local job = type(name) == 'string' and Jobs.list[name] or nil
    local location = job and type(id) == 'number' and findLocation(job, id) or nil
    if not location or location.type ~= kind then return nil end
    if not isNear(source, at or location.coords, location.radius) then return nil end
    local current = Framework.getJob(source)
    if location.access == 'public' then return job, location, current end
    if not current or current.name ~= job.name or current.grade < location.requiredGrade then
        notify(source, T('not_allowed'))
        return nil
    end
    if kind ~= 'duty' and not current.onDuty then
        notify(source, T('need_duty'))
        return nil
    end
    return job, location, current
end

RegisterNetEvent('rps_jobs:duty', function(name, id)
    local source = source
    if tooFast(source, 'zone', 1000) then return end
    local job, _, current = checkLocation(source, name, id, 'duty')
    if not job then return end
    Framework.setDuty(source, not current.onDuty)
    notify(source, T(current.onDuty and 'now_off_duty' or 'now_on_duty'))
end)

RegisterNetEvent('rps_jobs:stash', function(name, id)
    local source = source
    if tooFast(source, 'zone', 1000) then return end
    local job, location = checkLocation(source, name, id, 'stash')
    if job then Inventory.openStash(source, job, location) end
end)

lib.callback.register('rps_jobs:wear', function(source, name, id, choice)
    if tooFast(source, 'wear', 500) then return false end
    local _, location, current = checkLocation(source, name, id, 'wardrobe')
    local outfit = location and type(choice) == 'number' and location.outfits[choice] or nil
    return outfit ~= nil and current.grade >= outfit.requiredGrade
end)

-- ── garage: one job vehicle per player ───────────────────────────────────────────────────────────────────────

-- The client knows what kind of vehicle a model is; a wrong answer only makes its own spawn fail.
local VEHICLE_TYPES = { automobile = true, bike = true, boat = true, heli = true, plane = true, submarine = true, trailer = true }
local spawned = {}

-- The player's job vehicle while it still is the one made for them (the game reuses entity numbers).
local function jobVehicle(source)
    local spawn = spawned[source]
    if not spawn then return nil end
    local entity = NetworkGetEntityFromNetworkId(spawn.netId)
    if entity == 0 or not DoesEntityExist(entity) or GetEntityModel(entity) ~= spawn.model then return nil end
    return entity
end

function anyoneInside(vehicle)
    for seat = -1, 15 do
        if GetPedInVehicleSeat(vehicle, seat) ~= 0 then return true end
    end
    return false
end

-- Forgets the job vehicle and deletes it, unless someone sits in it.
local function removeJobVehicle(source)
    local entity = jobVehicle(source)
    spawned[source] = nil
    if entity and not anyoneInside(entity) then DeleteEntity(entity) end
end

local function spawnBlocked(c, own)
    local point = vector3(c.x, c.y, c.z)
    for _, vehicle in ipairs(GetAllVehicles()) do
        if vehicle ~= own and #(GetEntityCoords(vehicle) - point) < 3.0 then return true end
    end
    return false
end

RegisterNetEvent('rps_jobs:garage', function(name, id, choice, vehicleType)
    local source = source
    if tooFast(source, 'zone', 1000) then return end
    local job, location = checkLocation(source, name, id, 'garage')
    local vehicle = job and type(choice) == 'number' and job.vehicles[choice] or nil
    if not vehicle then return end
    if not VEHICLE_TYPES[vehicleType] then vehicleType = 'automobile' end
    local previous = jobVehicle(source)
    -- Otherwise a friend driving each one away would mean any number of vehicles.
    if previous and anyoneInside(previous) then return notify(source, T('vehicle_in_use')) end
    if spawnBlocked(location.spawn, previous) then return notify(source, T('spawn_blocked')) end
    removeJobVehicle(source)
    local s = location.spawn
    local entity = CreateVehicleServerSetter(GetHashKey(vehicle.model), vehicleType, s.x, s.y, s.z, s.heading)
    if not entity or entity == 0 then return notify(source, T('spawn_failed')) end
    spawned[source] = { netId = NetworkGetNetworkIdFromEntity(entity), model = GetEntityModel(entity) }
    OnJobVehicle(source, entity, job.name)
    notify(source, T('vehicle_ready', vehicle.label))
end)

onLeave(removeJobVehicle)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for source in pairs(spawned) do removeJobVehicle(source) end
end)
