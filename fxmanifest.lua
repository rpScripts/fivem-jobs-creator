fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'rps_jobscreator'
author 'RPScripts'
description 'Jobs Creator Lite: create and edit jobs in the game, without a restart. ESX, QBCore and Qbox.'
version '0.9.0'
repository 'https://github.com/rpScripts/fivem-jobs-creator'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'shared/edition.lua',
    'shared/locale.lua',
    'shared/schema.lua',
}

client_scripts {
    'client/main.lua',
    'client/zones.lua',
    'client/editor.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/util.lua',
    'server/validate.lua',
    'server/framework.lua',
    'server/inventory.lua',
    'server/integrations.lua',
    'server/store.lua',
    'server/zones.lua',
    'server/admin.lua',
}

ui_page 'web/index.html'

files {
    'web/index.html',
    'web/*.css',
    'web/*.js',
    'web/*.json',
    'locales/*.json',
}

dependencies {
    '/onesync',
    'ox_lib',
    'oxmysql',
}
