-- The menu's requests. Every one checks the permission again.
function isAdmin(source)
    return IsPlayerAceAllowed(source, 'command.' .. Config.Command)
end

-- Registers a menu request: function(source, ...) → table. Without the permission the answer is { denied = true }.
function adminRequest(name, handler)
    lib.callback.register('rps_jobs:admin:' .. name, function(source, ...)
        if not isAdmin(source) then return { denied = true } end
        if not Jobs.ready then return { starting = true } end
        return handler(source, ...)
    end)
end

function entryOf(name)
    local meta = Jobs.meta[name]
    return { job = Jobs.list[name], revision = meta.revision, adopted = meta.adopted, updatedBy = meta.updatedBy, online = #Framework.members(name) }
end

-- The failure of a save in the menu's language. `path` points to the field, `current` is what is stored instead.
function failureOf(failure, name)
    local issue = failure.problem
    if issue then return { path = issue.path, message = T(issue.key, table.unpack(issue.args)) } end
    if failure.exists then return { exists = true } end
    if failure.conflict then return { message = T('conflict'), conflict = true, current = Jobs.list[name] and entryOf(name) or nil } end
    return { message = T('framework_refused', failure.framework) }
end

-- ── setup check ──────────────────────────────────────────────────────────────────────────────────────────────

-- Other files add functions here: function(add), add(ok, text key, ...).
SetupChecks = {}

SetupChecks[#SetupChecks + 1] = function(add)
    add(true, 'check_framework', Framework.name)
    add(GetConvar('onesync', 'off') ~= 'off', 'check_onesync')
    add(Inventory.name ~= nil, Inventory.name and 'check_inventory' or 'check_no_inventory', Inventory.name)
    local target = GetResourceState('ox_target') == 'started' and 'ox_target' or GetResourceState('qb-target') == 'started' and 'qb-target' or nil
    for name, job in pairs(Jobs.list) do
        if job.interaction and job.interaction ~= 'marker' and not target then add(false, 'check_no_target', name, job.interaction) end
    end
    for name, reason in pairs(Jobs.broken) do add(false, 'check_broken', name, reason) end
    if Framework.name == 'qbox' and GetConvar('qbx:cleanPlayerGroups', 'false') == 'true' then add(false, 'check_clean_groups') end
end

itemInstallText = function() end -- Pro: missing items as lines for the inventory's item list

local function setup()
    local results = {}
    for _, run in ipairs(SetupChecks) do
        run(function(ok, key, ...) results[#results + 1] = { ok = ok, text = T(key, ...) } end)
    end
    return { checks = results, install = itemInstallText() }
end

-- ── requests ─────────────────────────────────────────────────────────────────────────────────────────────────

adminRequest('open', function()
    local entries = {}
    for name in pairs(Jobs.list) do entries[#entries + 1] = entryOf(name) end
    table.sort(entries, function(a, b) return a.job.label:lower() < b.job.label:lower() end)
    return { jobs = entries, items = Inventory.items(), setup = setup(), framework = Framework.name }
end)

adminRequest('save', function(source, value, revision, adopt)
    if tooFast(source, 'save', 500) then return { message = T('too_fast') } end
    local job, failure = Jobs.save(value, { revision = type(revision) == 'number' and revision or nil, adopt = adopt == true, by = GetPlayerName(source) })
    if not job then return failureOf(failure, type(value) == 'table' and value.name) end
    log('%s saved the job %s.', GetPlayerName(source), job.name)
    return { saved = entryOf(job.name), setup = setup() }
end)

adminRequest('remove', function(source, name, revision)
    if type(name) ~= 'string' or not Jobs.remove(name, revision) then return { message = T('conflict') } end
    log('%s removed the job %s.', GetPlayerName(source), name)
    return { removed = true, setup = setup() }
end)

-- Puts the admin into a grade of the job, on duty or not, to try it out.
adminRequest('join', function(source, name, grade)
    local job = type(name) == 'string' and Jobs.list[name] or nil
    if not job or type(grade) ~= 'number' or not job.grades[grade + 1] then return { message = T('failed') } end
    if not Framework.setJob(source, name, grade, true) then return { message = T('failed') } end
    return { joined = true }
end)

RegisterCommand(Config.Command, function(source)
    if source == 0 then return log('Use this command in the game.') end
    if not isAdmin(source) then return notify(source, T('no_permission', Config.Command)) end
    TriggerClientEvent('rps_jobs:open', source)
end, false)

-- Takes the admin to a zone.
adminRequest('goto', function(source, x, y, z, heading)
    local ped = GetPlayerPed(source)
    local function valid(value) return type(value) == 'number' and math.abs(value) <= 20000 end -- false for NaN
    if not (valid(x) and valid(y) and valid(z)) then return { message = T('failed') } end
    SetEntityCoords(ped, x + 0.0, y + 0.0, z - 0.9, false, false, false, false)
    if type(heading) == 'number' then SetEntityHeading(ped, heading + 0.0) end
    return {}
end)
