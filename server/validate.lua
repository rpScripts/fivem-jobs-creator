-- Checks a job against Schema. Returns a clean copy (known fields only, numbers in the type the game needs), or nil and
-- the first problem: { path = 'locations.2.label', key = <locale key>, args = { ... } }.
Checks = {} -- extra rules across fields: function(job, fail)

local function problem(path, key, ...)
    error({ path = path, key = key, args = { ... } }, 0)
end

local function join(path, key)
    return path == '' and tostring(key) or ('%s.%s'):format(path, key)
end

local check -- function(field, value, path) → clean value

local function number(value, min, max, path)
    if type(value) ~= 'number' or value ~= value then problem(path, 'err_number') end
    if value < min or value > max then problem(path, 'err_range', min, max) end
    return value
end

local function object(fields, value, path)
    if type(value) ~= 'table' then problem(path, 'err_type') end
    local clean, known = {}, {}
    for _, field in ipairs(fields) do
        known[field.key] = true
        local entry = value[field.key]
        if entry ~= nil then
            clean[field.key] = check(field, entry, join(path, field.key))
        elseif not field.optional then
            problem(join(path, field.key), 'err_missing')
        end
    end
    for key in pairs(value) do
        if not known[key] then problem(join(path, key), 'err_unknown') end
    end
    return clean
end

-- The number of entries of a list, or nil when the table is not a plain list.
local function listLength(value)
    if type(value) ~= 'table' then return nil end
    local count = 0
    for _ in pairs(value) do count = count + 1 end
    return count == #value and count or nil
end

local KINDS = {
    text = function(field, value, path)
        if type(value) ~= 'string' then problem(path, 'err_missing') end
        value = value:match('^%s*(.-)%s*$')
        if value == '' then problem(path, 'err_missing') end
        local length = utf8.len(value)
        if not length or value:find('%c') then problem(path, 'err_text') end
        if length > field.max then problem(path, 'err_long', field.max) end
        return value
    end,
    slug = function(field, value, path)
        if type(value) ~= 'string' or value == '' then problem(path, 'err_missing') end
        if #value < field.min or #value > field.max or not value:match(field.pattern) then
            problem(path, 'err_slug', field.min, field.max)
        end
        return value
    end,
    int = function(field, value, path)
        value = number(value, field.min, field.max, path)
        if value % 1 ~= 0 then problem(path, 'err_whole') end
        return math.floor(value)
    end,
    number = function(field, value, path)
        return number(value, field.min, field.max, path) + 0.0
    end,
    bool = function(_, value, path)
        if type(value) ~= 'boolean' then problem(path, 'err_type') end
        return value
    end,
    choice = function(field, value, path)
        for _, allowed in ipairs(field.values) do
            if value == allowed then return value end
        end
        problem(path, 'err_choice')
    end,
    color = function(_, value, path)
        if type(value) ~= 'string' or not value:match('^#%x%x%x%x%x%x$') or value ~= value:lower() then problem(path, 'err_color') end
        return value
    end,
    coords = function(_, value, path)
        if type(value) ~= 'table' then problem(path, 'err_coords') end
        local clean = {}
        for axis, limits in pairs(Schema.coords) do
            clean[axis] = number(value[axis], limits[1], limits[2], join(path, axis)) + 0.0
        end
        for key in pairs(value) do
            if not Schema.coords[key] then problem(join(path, key), 'err_unknown') end
        end
        return clean
    end,
    object = function(field, value, path)
        return object(field.fields, value, path)
    end,
    list = function(field, value, path)
        local length = listLength(value)
        if not length then problem(path, 'err_type') end
        if length < field.min then problem(path, 'err_few', field.min) end
        if length > field.max then problem(path, 'err_many', field.max) end
        local clean = {}
        for index, entry in ipairs(value) do clean[index] = check(field.of, entry, join(path, index)) end
        return clean
    end,
    set = function(field, value, path)
        local length = listLength(value)
        if not length then problem(path, 'err_type') end
        if length > #field.values then problem(path, 'err_many', #field.values) end
        local clean = {}
        for index, entry in ipairs(value) do
            for _, allowed in ipairs(field.values) do
                if entry == allowed then clean[index] = entry end
            end
            if clean[index] == nil then problem(join(path, index), 'err_choice') end
        end
        return clean
    end,
    location = function(_, value, path)
        if type(value) ~= 'table' then problem(path, 'err_type') end
        local extra = type(value.type) == 'string' and Schema.types[value.type] or nil
        if not extra then problem(join(path, 'type'), 'err_zone') end
        local fields = { { key = 'type', kind = 'slug', min = 1, max = 20, pattern = '^[a-z]+$' } }
        for _, field in ipairs(Schema.location) do fields[#fields + 1] = field end
        for _, field in ipairs(extra) do fields[#fields + 1] = field end
        return object(fields, value, path)
    end,
}

check = function(field, value, path)
    return KINDS[field.kind](field, value, path)
end

-- Reports the first entry whose `key` appeared before.
function requireUnique(list, key, path, message, fail)
    local seen = {}
    for index, entry in ipairs(list) do
        if seen[entry[key]] then fail(('%s.%d.%s'):format(path, index, key), message) end
        seen[entry[key]] = true
    end
end

Checks[#Checks + 1] = function(job, fail)
    requireUnique(job.grades, 'name', 'grades', 'err_unique', fail)
    if job.framework == 'esx' and #job.name > 20 then fail('name', 'err_esx_name') end -- users.job is VARCHAR(20)
    if job.name == 'unemployed' then fail('name', 'err_reserved') end
    if job.interaction == 'qb-target' and job.framework ~= 'qbcore' then fail('interaction', 'err_qbtarget') end
    for index, location in ipairs(job.locations) do
        local path = ('locations.%d'):format(index)
        if location.requiredGrade >= #job.grades then fail(path .. '.requiredGrade', 'err_grade') end
        if location.type == 'garage' and #job.vehicles == 0 then fail('vehicles', 'err_vehicles') end
        for place, outfit in ipairs(location.outfits or {}) do
            local outfitPath = ('%s.outfits.%d'):format(path, place)
            if outfit.requiredGrade >= #job.grades then fail(outfitPath .. '.requiredGrade', 'err_grade') end
            if #outfit.male == 0 and #outfit.female == 0 then fail(outfitPath .. '.male', 'err_outfit') end
        end
    end
end

function validateJob(value)
    local ok, result = pcall(function()
        local job = object(Schema.job, value, '')
        for _, rule in ipairs(Checks) do rule(job, problem) end
        return job
    end)
    if ok then return result end
    if type(result) ~= 'table' then error(result, 0) end
    return nil, result
end

function describeProblem(issue)
    return ('%s: %s'):format(issue.path, T(issue.key, table.unpack(issue.args)))
end
