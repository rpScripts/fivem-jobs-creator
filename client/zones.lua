-- What the player sees when using a duty point, stash, garage or wardrobe.

function menu(id, title, options)
    lib.registerContext({ id = id, title = title, options = options })
    lib.showContext(id)
end

Open.duty = function(job, location) TriggerServerEvent('rps_jobs:duty', job.name, location.id) end
Open.stash = function(job, location) TriggerServerEvent('rps_jobs:stash', job.name, location.id) end

-- The server creates the vehicle and has to know its kind; only the client can look that up by model.
local VEHICLE_TYPES = { [8] = 'bike', [13] = 'bike', [14] = 'boat', [15] = 'heli', [16] = 'plane', [21] = 'train' }

Open.garage = function(job, location)
    local function take(choice)
        local class = GetVehicleClassFromName(GetHashKey(job.vehicles[choice].model))
        TriggerServerEvent('rps_jobs:garage', job.name, location.id, choice, VEHICLE_TYPES[class] or 'automobile')
    end
    if #job.vehicles == 1 then return take(1) end
    local options = {}
    for choice, vehicle in ipairs(job.vehicles) do
        options[choice] = { title = vehicle.label, onSelect = function() take(choice) end }
    end
    menu('rps_garage', location.label, options)
end

-- ── wardrobe ─────────────────────────────────────────────────────────────────────────────────────────────────

local civilian = nil -- the clothes before the first job outfit

-- Outfits list components for the two freemode models only.
local function bodyOf(ped)
    local model = GetEntityModel(ped)
    if model == GetHashKey('mp_m_freemode_01') then return 'male' end
    if model == GetHashKey('mp_f_freemode_01') then return 'female' end
    return nil
end

-- The components a ped wears right now, in the format of an outfit.
function readClothes(ped)
    local clothes = {}
    for component = 0, 11 do
        clothes[#clothes + 1] = { component = component, drawable = GetPedDrawableVariation(ped, component), texture = GetPedTextureVariation(ped, component) }
    end
    return clothes
end

local function wear(ped, clothes)
    for _, c in ipairs(clothes) do SetPedComponentVariation(ped, c.component, c.drawable, c.texture, 0) end
end

Open.wardrobe = function(job, location)
    local body = bodyOf(PlayerPedId())
    if not body then return notify(T('freemode_only')) end
    local options = {}
    for choice, outfit in ipairs(location.outfits) do
        if Current and Current.grade >= outfit.requiredGrade and #outfit[body] > 0 then
            options[#options + 1] = {
                title = outfit.label,
                onSelect = function()
                    if not lib.callback.await('rps_jobs:wear', false, job.name, location.id, choice) then return end
                    local ped = PlayerPedId()
                    civilian = civilian or readClothes(ped)
                    wear(ped, outfit[body])
                end,
            }
        end
    end
    options[#options + 1] = {
        title = T('civilian'),
        disabled = civilian == nil,
        onSelect = function()
            wear(PlayerPedId(), civilian)
            civilian = nil
        end,
    }
    menu('rps_wardrobe', location.label, options)
end
