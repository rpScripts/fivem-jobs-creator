-- The jobs: stored in the table rps_jobs, registered in the framework, sent to every player.
Jobs = {
    ready = false,
    list = {}, -- name → job (the checked data of the menu, every zone with its id)
    meta = {}, -- name → { revision, nextLocation, adopted, updatedBy }
    broken = {}, -- name → problem: stored jobs this version can't run; their data stays as it is
}

-- Other files add functions here: ready() after the start, saved(job, meta) after every change.
Hooks = { ready = {}, saved = {} }

local busy = {} -- jobs being written right now

local changes = 0 -- counts every change, so a client notices when the full list it receives is already old

-- Latent: a server with many jobs would otherwise send one large packet to every joining player.
function Jobs.sync(target)
    if Jobs.ready then TriggerLatentClientEvent('rps_jobs:jobs', target, 250000, changes, Jobs.list) end
end

local function announce(name, job)
    changes = changes + 1
    TriggerClientEvent('rps_jobs:job', -1, changes, name, job)
end

RegisterNetEvent('rps_jobs:request', function()
    local source = source
    if not tooFast(source, 'request', 2000) then Jobs.sync(source) end
end)

-- What depends on this server and not on the job: the framework name and the target resource.
local function adapt(job)
    if type(job) ~= 'table' then return end
    job.framework = Framework.name
    if job.interaction == 'qb-target' and Framework.name ~= 'qbcore' then job.interaction = 'ox_target' end
end

-- Zones keep their id for good. One without an id takes over the id of a removed zone with the same type and name (a
-- job imported again from the web editor), else a new number that no earlier zone of the job ever had.
local function assignIds(job, before, nextLocation)
    local used, free = {}, {}
    for _, location in ipairs(job.locations) do
        if location.id and (used[location.id] or location.id >= nextLocation) then location.id = nil end
        if location.id then used[location.id] = true end
    end
    for _, location in ipairs(before and before.locations or {}) do
        if not used[location.id] then free[#free + 1] = location end
    end
    for _, location in ipairs(job.locations) do
        if not location.id then
            for index, old in ipairs(free) do
                if old.type == location.type and old.label == location.label then
                    location.id = old.id
                    table.remove(free, index)
                    break
                end
            end
        end
        if not location.id then
            location.id = nextLocation
            nextLocation = nextLocation + 1
        end
    end
    return nextLocation
end

local function write(job, meta)
    return MySQL.update.await('INSERT INTO rps_jobs (name, spec, revision, next_location, adopted, updated_by) VALUES (?, ?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE spec = VALUES(spec), revision = VALUES(revision), next_location = VALUES(next_location), adopted = VALUES(adopted), updated_by = VALUES(updated_by)', {
        job.name, json.encode(job), meta.revision, meta.nextLocation, meta.adopted and 1 or 0, meta.updatedBy,
    })
end

-- The clean copy of a job from outside, or nil and { problem }.
function Jobs.check(value)
    adapt(value)
    local job, issue = validateJob(value)
    if not job then return nil, { problem = issue } end
    return job
end

local function store(value, options)
    local job, failure = Jobs.check(value)
    if not job then return nil, failure end
    if Jobs.broken[job.name] then return nil, { problem = { path = 'name', key = 'err_broken', args = {} } } end -- its data stays
    local before, meta = Jobs.list[job.name], Jobs.meta[job.name]
    -- Two admins, one job: the second save must not silently undo the first.
    if (meta and meta.revision or 0) ~= (options.revision or 0) then return nil, { conflict = true } end
    local foreign = not meta and Framework.jobExists(job.name)
    if foreign and not options.adopt then return nil, { exists = true } end
    for _, rule in ipairs(Jobs.rules) do
        local clash = rule(job)
        if clash then return nil, { problem = clash } end
    end

    local nextLocation = assignIds(job, before, meta and meta.nextLocation or 1)
    local new = {
        revision = (meta and meta.revision or 0) + 1,
        nextLocation = nextLocation,
        adopted = meta and meta.adopted or foreign,
        updatedBy = options.by,
    }
    write(job, new)
    local called, ok, reason = pcall(Framework.registerJob, job, foreign or before ~= nil, before)
    if not called then ok, reason = false, ok end
    if not ok then
        if before then write(before, meta) else MySQL.update.await('DELETE FROM rps_jobs WHERE name = ?', { job.name }) end
        return nil, { framework = tostring(reason) }
    end
    Jobs.list[job.name], Jobs.meta[job.name] = job, new
    Inventory.registerStashes(job)
    announce(job.name, job)
    for _, hook in ipairs(Hooks.saved) do hook(job, new) end
    return job
end

-- Rules that need the other jobs: function(job) → problem or nil.
Jobs.rules = {}

-- options: revision (the one the edit started from, nil for a new job), adopt (take over a job the framework already
-- has), by (the admin's name). Returns the stored job, or nil and { problem | conflict | exists | framework }.
function Jobs.save(value, options)
    local name = type(value) == 'table' and value.name
    if type(name) ~= 'string' then return nil, { problem = { path = 'name', key = 'err_missing', args = {} } } end
    if busy[name] then return nil, { conflict = true } end
    busy[name] = true
    local ok, job, failure = pcall(store, value, options)
    busy[name] = nil
    if not ok then
        log('^1Saving the job %s failed: %s^0', name, job)
        return nil, { framework = T('see_console') }
    end
    return job, failure
end

-- An adopted job goes back to the framework with its players; a job made here is removed and its players become
-- unemployed.
function Jobs.remove(name, revision)
    local meta = Jobs.meta[name]
    if not meta or meta.revision ~= revision or busy[name] then return false end
    busy[name] = true
    local ok, reason = pcall(function()
        MySQL.update.await('DELETE FROM rps_jobs WHERE name = ?', { name })
        Jobs.list[name], Jobs.meta[name] = nil, nil
        announce(name, nil)
        if not meta.adopted then Framework.removeJob(name) end
    end)
    busy[name] = nil
    if not ok then log('^1Removing the job %s failed: %s^0', name, reason) end
    return ok
end

-- ── start ────────────────────────────────────────────────────────────────────────────────────────────────────

local function load()
    for _, row in ipairs(MySQL.query.await('SELECT name, spec, revision, next_location, adopted, updated_by FROM rps_jobs ORDER BY name') or {}) do
        local value = json.decode(row.spec)
        adapt(value)
        local job, issue = validateJob(value)
        if job then
            local meta = { revision = row.revision, nextLocation = row.next_location, adopted = row.adopted == 1 or row.adopted == true, updatedBy = row.updated_by }
            assignIds(job, nil, meta.nextLocation)
            -- ESX keeps its jobs in the database, the others only know them until the server stops.
            local ok, reason = true, nil
            if Framework.name ~= 'esx' or not Framework.jobExists(job.name) then ok, reason = Framework.registerJob(job) end
            if ok then
                Jobs.list[job.name], Jobs.meta[job.name] = job, meta
                Inventory.registerStashes(job)
            else
                Jobs.broken[row.name] = tostring(reason)
            end
        else
            Jobs.broken[row.name] = describeProblem(issue)
        end
        if Jobs.broken[row.name] then log('^3The job %s was not loaded: %s^0', row.name, Jobs.broken[row.name]) end
    end
end

CreateThread(function()
    MySQL.ready.await()
    MySQL.query.await('CREATE TABLE IF NOT EXISTS rps_jobs (name VARCHAR(32) NOT NULL PRIMARY KEY, spec LONGTEXT NOT NULL, revision INT NOT NULL, next_location INT NOT NULL, adopted TINYINT NOT NULL DEFAULT 0, updated_by VARCHAR(64) NULL, updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP)')
    if not Framework.init() then return log('^1No framework found. Start qbx_core, qb-core or es_extended before this resource.^0') end
    Inventory.init()
    load()
    for _, hook in ipairs(Hooks.ready) do hook() end
    Jobs.ready = true
    Jobs.sync(-1)
    local count = 0
    for _ in pairs(Jobs.list) do count = count + 1 end
    log('%d jobs loaded (%s, %s).', count, Framework.name, Inventory.name or 'no supported inventory')
end)
