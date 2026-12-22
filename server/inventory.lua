-- ox_inventory (every framework) or qb-inventory 2.x (QBCore). Without one of them stashes and items stay off and the
-- setup check in the menu says so.
Inventory = { name = nil }

function Inventory.init()
    for _, resource in ipairs({ 'ox_inventory', 'qb-inventory' }) do
        if GetResourceState(resource) == 'started' then
            Inventory.name = resource
            return
        end
    end
end

-- All items the inventory knows: name → label.
function Inventory.items()
    local items = {}
    local source = {}
    if Inventory.name == 'ox_inventory' then
        source = exports['ox_inventory']:Items() or {}
    elseif Inventory.name == 'qb-inventory' then
        source = Framework.qbShared('Items')
    end
    for name, item in pairs(source) do items[name] = item.label or name end
    return items
end

-- The id depends on the zone's permanent id, so a stash keeps its contents when other zones come and go.
local function stashId(job, location)
    return ('rps_%s_%d'):format(job.name, location.id)
end

-- shortcut: ox_inventory checks job, grade and place itself, but not duty; add its openInventory hook if that matters
function Inventory.registerStashes(job)
    if Inventory.name ~= 'ox_inventory' then return end
    for _, location in ipairs(job.locations) do
        if location.type == 'stash' then
            local c = location.coords
            exports['ox_inventory']:RegisterStash(stashId(job, location), location.label, location.slots, location.maxWeight, false, { [job.name] = location.requiredGrade }, vector3(c.x, c.y, c.z))
        end
    end
end

function Inventory.openStash(source, job, location)
    if Inventory.name == 'ox_inventory' then
        exports['ox_inventory']:forceOpenInventory(source, 'stash', stashId(job, location))
    elseif Inventory.name == 'qb-inventory' then
        exports['qb-inventory']:OpenInventory(source, stashId(job, location), { label = location.label, maxweight = location.maxWeight, slots = location.slots })
    else
        notify(source, T('no_inventory'))
    end
end

function Inventory.count(source, name)
    if not Inventory.name then return 0 end
    return exports[Inventory.name]:GetItemCount(source, name) or 0
end

function Inventory.canCarry(source, name, amount)
    if Inventory.name == 'ox_inventory' then return exports['ox_inventory']:CanCarryItem(source, name, amount) == true end
    if Inventory.name == 'qb-inventory' then return exports['qb-inventory']:CanAddItem(source, name, amount) == true end
    return false
end

function Inventory.add(source, name, amount, reason)
    if Inventory.name == 'ox_inventory' then return exports['ox_inventory']:AddItem(source, name, amount) == true end
    if Inventory.name == 'qb-inventory' then return exports['qb-inventory']:AddItem(source, name, amount, false, false, reason) == true end
    return false
end

function Inventory.remove(source, name, amount, reason)
    if Inventory.name == 'ox_inventory' then return exports['ox_inventory']:RemoveItem(source, name, amount) == true end
    if Inventory.name ~= 'qb-inventory' or Inventory.count(source, name) < amount then return false end
    -- qb-inventory takes from one slot at a time, so go through the stacks.
    local left = amount
    for _, stack in ipairs(exports['qb-inventory']:GetItemsByName(source, name) or {}) do
        local take = math.min(left, stack.amount)
        if take > 0 and exports['qb-inventory']:RemoveItem(source, name, take, stack.slot, reason) then left = left - take end
        if left == 0 then return true end
    end
    if left < amount then Inventory.add(source, name, amount - left, reason) end -- partly taken: give it back
    return false
end

-- Another player's inventory (search action).
function Inventory.openPlayer(source, target)
    if Inventory.name == 'ox_inventory' then
        exports['ox_inventory']:forceOpenInventory(source, 'player', target)
    elseif Inventory.name == 'qb-inventory' then
        exports['qb-inventory']:OpenInventoryById(source, target)
    end
end
