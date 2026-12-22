-- What a job consists of. The server checks every save against this table (server/validate.lua) and the menu builds
-- its forms from it, so a limit is written down once. The format is the one of the web editor on rpscripts.net.
--
-- kind: text (one line), slug (identifier), int, number, bool, choice, coords, color, list, object, set (several of `values`)
-- widget: which picker the menu shows for the value (web/form.js)
MAX_GRADES = 20

local function slug(key, min, max, options)
    local field = { key = key, kind = 'slug', min = min, max = max, pattern = '^[a-z][a-z0-9_]*$' }
    for name, value in pairs(options or {}) do field[name] = value end
    return field
end

local function optional(field)
    field.optional = true
    return field
end

local grade = { key = 'requiredGrade', kind = 'int', min = 0, max = MAX_GRADES - 1, widget = 'grade' }
local component = {
    kind = 'object',
    fields = {
        { key = 'component', kind = 'int', min = 0, max = 11, widget = 'clothing' },
        { key = 'drawable', kind = 'int', min = 0, max = 1000 },
        { key = 'texture', kind = 'int', min = 0, max = 100 },
    },
}

Schema = {
    job = {
        slug('name', 2, 32),
        { key = 'label', kind = 'text', max = 50 },
        { key = 'framework', kind = 'choice', values = { 'qbcore', 'qbox', 'esx' }, hidden = true },
        optional(slug('type', 2, 20)),
        { key = 'defaultDuty', kind = 'bool' },
        { key = 'offDutyPay', kind = 'bool' },
        {
            key = 'grades', kind = 'list', min = 1, max = MAX_GRADES,
            of = {
                kind = 'object',
                fields = {
                    slug('name', 1, 32),
                    { key = 'label', kind = 'text', max = 50 },
                    { key = 'salary', kind = 'int', min = 0, max = 1000000 },
                    { key = 'isBoss', kind = 'bool' },
                },
            },
        },
        {
            key = 'vehicles', kind = 'list', min = 0, max = 20,
            of = {
                kind = 'object',
                fields = {
                    { key = 'model', kind = 'slug', min = 1, max = 32, pattern = '^[a-z0-9_]+$', widget = 'vehicle' },
                    { key = 'label', kind = 'text', max = 50 },
                },
            },
        },
        { key = 'locations', kind = 'list', min = 0, max = 30, of = { kind = 'location' } },
        optional({ key = 'interaction', kind = 'choice', values = { 'marker', 'ox_target', 'qb-target' } }),
    },

    -- Fields every zone has.
    location = {
        optional({ key = 'id', kind = 'int', min = 1, max = 1000000, hidden = true }),
        { key = 'label', kind = 'text', max = 50 },
        { key = 'coords', kind = 'coords' },
        grade,
        optional({ key = 'radius', kind = 'number', min = 0.5, max = 25 }),
        optional({
            key = 'marker', kind = 'object',
            fields = { { key = 'type', kind = 'int', min = 0, max = 43, widget = 'marker' }, { key = 'color', kind = 'color' } },
        }),
        optional({
            key = 'blip', kind = 'object',
            fields = { { key = 'sprite', kind = 'int', min = 1, max = 900, widget = 'blip' }, { key = 'color', kind = 'int', min = 0, max = 85, widget = 'blipColor' } },
        }),
        optional({
            key = 'ped', kind = 'object',
            fields = { { key = 'model', kind = 'slug', min = 1, max = 40, pattern = '^[a-z0-9_]+$', widget = 'ped' } },
        }),
    },

    -- Additional fields per zone type; `order` is the order in the menu.
    order = { 'duty', 'stash', 'garage', 'wardrobe' },
    types = {
        duty = {},
        stash = {
            { key = 'slots', kind = 'int', min = 1, max = 200 },
            { key = 'maxWeight', kind = 'int', min = 1000, max = 1000000 },
        },
        garage = { { key = 'spawn', kind = 'coords' } },
        wardrobe = {
            {
                key = 'outfits', kind = 'list', min = 1, max = 10,
                of = {
                    kind = 'object',
                    fields = {
                        { key = 'label', kind = 'text', max = 50 },
                        grade,
                        { key = 'male', kind = 'list', min = 0, max = 12, of = component },
                        { key = 'female', kind = 'list', min = 0, max = 12, of = component },
                    },
                },
            },
        },
    },

    coords = { x = { -8000, 8000 }, y = { -8000, 10000 }, z = { -200, 2000 }, heading = { 0, 360 } },
}

-- A zone of a job by its permanent id (list positions change when zones are added or removed).
function findLocation(job, id)
    for _, location in ipairs(job.locations) do
        if location.id == id then return location end
    end
end

-- The lowest grade marked as boss, or the highest grade when none is.
function bossGrade(job)
    for index, entry in ipairs(job.grades) do
        if entry.isBoss then return index - 1 end
    end
    return #job.grades - 1
end
