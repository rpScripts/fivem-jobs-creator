-- Connections to other resources. Add your own key or fuel script here.

-- Called on the server after a player took a vehicle out of a job garage.
function OnJobVehicle(source, vehicle, jobName)
    if GetResourceState('qbx_vehiclekeys') == 'started' then
        exports['qbx_vehiclekeys']:GiveKeys(source, vehicle)
    elseif GetResourceState('qb-vehiclekeys') == 'started' then
        exports['qb-vehiclekeys']:GiveKeys(source, GetVehicleNumberPlateText(vehicle))
    end
    TriggerEvent('rps_jobs:vehicleSpawned', source, NetworkGetNetworkIdFromEntity(vehicle), jobName)
end
