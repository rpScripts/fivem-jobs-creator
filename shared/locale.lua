-- T('key', ...) returns the text in Config.Locale (English when a text is missing), formatted with the arguments.
local function read(language)
    local file = LoadResourceFile(GetCurrentResourceName(), ('locales/%s.json'):format(language))
    return file and json.decode(file) or {}
end

Locale = read('en')
if Config.Locale ~= 'en' then
    for key, value in pairs(read(Config.Locale)) do Locale[key] = value end
end

function T(key, ...)
    local text = Locale[key] or key
    return select('#', ...) > 0 and text:format(...) or text
end

function money(amount)
    return Config.Money:format(amount)
end
