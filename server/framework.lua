-- One set of functions for Qbox, QBCore and ESX. The framework is detected when the resource starts.
Framework = { name = nil }
local core

local FRAMEWORKS = {
    { name = 'qbox', resource = 'qbx_core' }, -- first: qbx_core also answers to the name qb-core
    { name = 'qbcore', resource = 'qb-core' },
    { name = 'esx', resource = 'es_extended' },
}

-- Waits until a framework runs; false after 30 seconds without one.
function Framework.init()
    for _ = 1, 60 do
        for _, entry in ipairs(FRAMEWORKS) do
            if GetResourceState(entry.resource) == 'started' then
                Framework.name = entry.name
                if entry.name == 'qbcore' then core = exports['qb-core']:GetCoreObject() end
                if entry.name == 'esx' then core = exports['es_extended']:getSharedObject() end
                return true
            end
        end
        Wait(500)
    end
    return false
end

local function player(source)
    if Framework.name == 'esx' then return core.GetPlayerFromId(source) end
    if Framework.name == 'qbox' then return exports['qbx_core']:GetPlayer(source) end
    return core.Functions.GetPlayer(source)
end

-- ── the player's job ─────────────────────────────────────────────────────────────────────────────────────────

-- { name, grade, onDuty } of the player's current job, or nil while no character is loaded.
function Framework.getJob(source)
    if not Framework.name then return nil end
    local character = player(source)
    if not character then return nil end
    if Framework.name == 'esx' then
        local job = character.getJob()
        return { name = job.name, grade = job.grade, onDuty = job.onDuty ~= false }
    end
    local job = character.PlayerData.job
    return { name = job.name, grade = job.grade.level, onDuty = job.onduty }
end

function Framework.setDuty(source, onDuty)
    local character = player(source)
    if not character then return end
    if Framework.name == 'esx' then
        character.setJob(character.job.name, character.job.grade, onDuty)
    else
        character.Functions.SetJobDuty(onDuty)
    end
end

-- Puts a player into a grade of a job and keeps their duty state when they already had the job.
-- Qbox allows several jobs per player and refuses one too many; `replace` drops the current one for it instead.
function Framework.setJob(source, name, grade, replace)
    local character = player(source)
    if not character then return false end
    local before = Framework.getJob(source)
    local duty = nil -- nil: the job's own default for someone new
    if before and before.name == name then duty = before.onDuty end
    if Framework.name == 'esx' then
        if not core.DoesJobExist(name, grade) then return false end
        character.setJob(name, grade, duty)
        return true
    end
    if Framework.name == 'qbox' then
        -- qbx_core knows several jobs per player: add or regrade this one, then make it the current one.
        local citizenid = character.PlayerData.citizenid
        if replace and before.name ~= name then
            if exports['qbx_core']:SetJob(source, name, grade) ~= true then return false end
        else
            if exports['qbx_core']:AddPlayerToJob(citizenid, name, grade) ~= true then return false end
            if exports['qbx_core']:SetPlayerPrimaryJob(citizenid, name) ~= true then return false end
        end
    elseif character.Functions.SetJob(name, grade) ~= true then
        return false
    end
    if duty ~= nil then Framework.setDuty(source, duty) end
    return true
end

function Framework.fire(source, name)
    local character = player(source)
    if not character then return false end
    if Framework.name == 'esx' then
        character.setJob('unemployed', 0, false)
        return true
    end
    if Framework.name == 'qbox' then return exports['qbx_core']:RemovePlayerFromJob(character.PlayerData.citizenid, name) == true end
    return character.Functions.SetJob('unemployed', 0) == true
end

-- Online players whose current job this is: { { source, job } }.
function Framework.members(name)
    local members = {}
    for _, id in ipairs(GetPlayers()) do
        local source = tonumber(id)
        local job = source and Framework.getJob(source)
        if job and job.name == name then members[#members + 1] = { source = source, job = job } end
    end
    return members
end

function Framework.getName(source)
    local character = player(source)
    if not character then return nil end
    if Framework.name == 'esx' then return character.getName() end
    local info = character.PlayerData.charinfo
    return ('%s %s'):format(info.firstname, info.lastname)
end

-- ── registering jobs while the server runs ───────────────────────────────────────────────────────────────────

-- One list of qb-core ('Jobs', 'Items'). The whole core object is copied on every call, vehicles and all, which stalls the
-- server for a moment; older versions have nothing else.
function Framework.qbShared(name)
    local ok, list = pcall(function() return exports['qb-core']:GetShared(name) end)
    return ok and list or exports['qb-core']:GetCoreObject().Shared[name] or {}
end

-- The framework's own entry of a job (nil when it has none).
local function existing(name)
    if Framework.name == 'qbox' then return exports['qbx_core']:GetJob(name) end
    if Framework.name == 'qbcore' then return Framework.qbShared('Jobs')[name] end
    return MySQL.scalar.await('SELECT label FROM jobs WHERE name = ?', { name })
end

function Framework.jobExists(name)
    return existing(name) ~= nil
end

-- QBCore uses text keys for grades, Qbox numbers. `type` (leo, ems …) is what other resources look at.
local function sharedJob(job, current)
    local grades = {}
    for index, grade in ipairs(job.grades) do
        local level = index - 1
        grades[Framework.name == 'qbcore' and tostring(level) or level] = { name = grade.label, payment = grade.salary, isboss = grade.isBoss }
    end
    return {
        label = job.label,
        type = job.type or type(current) == 'table' and current.type or nil,
        defaultDuty = job.defaultDuty,
        offDutyPay = job.offDutyPay,
        grades = grades,
    }
end

-- ESX reads jobs from its tables. ESX.CreateJob ignores changes to a job it knows, so the rows are written here;
-- uniforms that other resources stored in a grade (skin_male, skin_female) stay.
local function registerEsx(job)
    if existing(job.name) then
        MySQL.update.await('UPDATE jobs SET label = ? WHERE name = ?', { job.label, job.name })
    else
        MySQL.insert.await('INSERT INTO jobs (name, label) VALUES (?, ?)', { job.name, job.label })
    end
    -- ESX has the column since 1.13.5.
    if job.type and MySQL.scalar.await("SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'jobs' AND column_name = 'type'") == 1 then
        MySQL.update.await('UPDATE jobs SET type = ? WHERE name = ?', { job.type, job.name })
    end
    local known = {}
    for _, row in ipairs(MySQL.query.await('SELECT grade FROM job_grades WHERE job_name = ?', { job.name }) or {}) do known[row.grade] = true end
    for index, grade in ipairs(job.grades) do
        local level = index - 1
        if known[level] then
            MySQL.update.await('UPDATE job_grades SET name = ?, label = ?, salary = ? WHERE job_name = ? AND grade = ?', { grade.name, grade.label, grade.salary, job.name, level })
        else
            MySQL.insert.await('INSERT INTO job_grades (job_name, grade, name, label, salary, skin_male, skin_female) VALUES (?, ?, ?, ?, ?, ?, ?)', { job.name, level, grade.name, grade.label, grade.salary, '{}', '{}' })
        end
    end
    MySQL.update.await('DELETE FROM job_grades WHERE job_name = ? AND grade >= ?', { job.name, #job.grades })
    core.RefreshJobs()
    return true
end

-- Where the members of each old grade go, as a list (first entry: grade 0). Grades are recognised by their ID, so nobody
-- moves up because a grade below was removed. Members of a removed grade go to the next lower one. A grade whose ID was
-- changed keeps its members. Without an earlier version of the job (taken over from the framework) the numbers stay. The
-- last entry is for numbers the job doesn't have: the highest grade without boss rights, so nobody becomes boss by it.
local function gradeMoves(before, job)
    local moves, rest = {}, 0
    for index, grade in ipairs(job.grades) do
        if not grade.isBoss then rest = index - 1 end
    end
    if not before then
        for index in ipairs(job.grades) do moves[index] = index - 1 end
        moves[#moves + 1] = rest
        return moves
    end
    local new, old = {}, {}
    for index, grade in ipairs(job.grades) do new[grade.name] = index - 1 end
    for _, grade in ipairs(before.grades) do old[grade.name] = true end
    for index, grade in ipairs(before.grades) do
        local same = job.grades[index]
        moves[index] = new[grade.name] or same and not old[same.name] and index - 1 or moves[index - 1] or 0
    end
    moves[#moves + 1] = rest
    return moves
end

-- Offline members. MySQL's SUBSTRING_INDEX picks the entry of the list; grades beyond the list get its last one. Runs
-- before the job is registered: QBCore takes the whole job away at login when its grade is unknown.
local function moveOffline(name, moves)
    local list = table.concat(moves, ',')
    if Framework.name == 'esx' then
        MySQL.update.await("UPDATE users SET job_grade = CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(?, ',', job_grade + 1), ',', -1) AS SIGNED) WHERE job = ?", { list, name })
        return
    end
    MySQL.update.await("UPDATE players SET job = JSON_SET(job, '$.grade.level', CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(?, ',', CAST(JSON_EXTRACT(job, '$.grade.level') AS SIGNED) + 1), ',', -1) AS SIGNED)) WHERE JSON_UNQUOTE(JSON_EXTRACT(job, '$.name')) = ?", { list, name })
    if Framework.name == 'qbox' then
        MySQL.update.await("UPDATE player_groups SET grade = CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(?, ',', grade + 1), ',', -1) AS SIGNED) WHERE type = 'job' AND `group` = ?", { list, name })
    end
end

-- Creates or updates the job in the framework; online members get the new grade data at once.
-- `move`: a change of a job that may have members (not the start of the resource); `before`: its version until now, nil
-- for a job taken over from the framework. true, or false and the framework's reason.
function Framework.registerJob(job, move, before)
    local members = Framework.members(job.name)
    local moves = gradeMoves(before, job)
    if move then moveOffline(job.name, moves) end
    local ok, reason
    if Framework.name == 'esx' then
        ok = registerEsx(job)
    elseif Framework.name == 'qbox' then
        ok, reason = exports['qbx_core']:CreateJob(job.name, sharedJob(job, existing(job.name)), false)
    else
        local current = existing(job.name)
        if current then
            ok, reason = exports['qb-core']:UpdateJob(job.name, sharedJob(job, current))
        else
            ok, reason = exports['qb-core']:AddJob(job.name, sharedJob(job))
        end
    end
    if not ok then return false, reason end
    for _, member in ipairs(members) do
        Framework.setJob(member.source, job.name, moves[member.job.grade + 1] or moves[#moves])
        Framework.setDuty(member.source, member.job.onDuty)
    end
    if Framework.name == 'qbox' and move then
        -- Online players with this as a second job: qbx_core keeps their grade in memory.
        for _, id in ipairs(GetPlayers()) do
            local character = player(tonumber(id))
            local grade = character and character.PlayerData.job.name ~= job.name and character.PlayerData.jobs[job.name]
            if grade then exports['qbx_core']:AddPlayerToJob(character.PlayerData.citizenid, job.name, moves[grade + 1] or moves[#moves]) end
        end
    end
    return true
end

-- Removes the job; its players, online or not, become unemployed.
function Framework.removeJob(name)
    for _, member in ipairs(Framework.members(name)) do Framework.fire(member.source, name) end
    if Framework.name == 'esx' then
        MySQL.update.await("UPDATE users SET job = 'unemployed', job_grade = 0 WHERE job = ?", { name })
        MySQL.update.await('DELETE FROM job_grades WHERE job_name = ?', { name })
        MySQL.update.await('DELETE FROM jobs WHERE name = ?', { name })
        core.RefreshJobs()
        return
    end
    if Framework.name == 'qbox' then
        exports['qbx_core']:RemoveJob(name, false)
        MySQL.update.await("DELETE FROM player_groups WHERE type = 'job' AND `group` = ?", { name })
    else
        exports['qb-core']:RemoveJob(name)
    end
    local unemployed = { name = 'unemployed', label = 'Civilian', payment = 10, onduty = true, isboss = false, grade = { name = 'Freelancer', level = 0 } }
    MySQL.update.await("UPDATE players SET job = ? WHERE JSON_UNQUOTE(JSON_EXTRACT(job, '$.name')) = ?", { json.encode(unemployed), name })
end

-- ── money ────────────────────────────────────────────────────────────────────────────────────────────────────

local ESX_ACCOUNTS = { cash = 'money', bank = 'bank' }

function Framework.getMoney(source, account)
    local character = player(source)
    if not character then return 0 end
    if Framework.name == 'esx' then
        local entry = character.getAccount(ESX_ACCOUNTS[account])
        return entry and entry.money or 0
    end
    if Framework.name == 'qbox' then return exports['qbx_core']:GetMoney(source, account) or 0 end
    return character.Functions.GetMoney(account) or 0
end

function Framework.addMoney(source, account, amount, reason)
    local character = player(source)
    if not character then return false end
    if Framework.name == 'esx' then return character.addAccountMoney(ESX_ACCOUNTS[account], amount, reason) ~= false end
    if Framework.name == 'qbox' then return exports['qbx_core']:AddMoney(source, account, amount, reason) == true end
    return character.Functions.AddMoney(account, amount, reason) == true
end

-- The balance is checked first on every framework: QBCore lets the bank go negative and ESX doesn't check at all.
function Framework.removeMoney(source, account, amount, reason)
    if Framework.getMoney(source, account) < amount then return false end
    local character = player(source)
    if Framework.name == 'esx' then return character.removeAccountMoney(ESX_ACCOUNTS[account], amount, reason) ~= false end
    if Framework.name == 'qbox' then return exports['qbx_core']:RemoveMoney(source, account, amount, reason) == true end
    return character.Functions.RemoveMoney(account, amount, reason) == true
end
