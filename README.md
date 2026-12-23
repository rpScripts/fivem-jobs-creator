# FiveM Jobs Creator (free) for ESX, QBCore and Qbox

Create and edit jobs **in the game**: grades, salaries, duty, storage, garages and wardrobes. Saved jobs are live at
once, without a server restart and without editing a config file.

**[Try the menu in your browser](https://jobs-creator.com/demo?utm_source=github&utm_medium=referral&utm_campaign=jobs-creator)** ·
[Docs](https://jobs-creator.com/docs?utm_source=github&utm_medium=referral&utm_campaign=jobs-creator)

![Zones of a job in the menu](docs/zones.png)

- One script for **ESX, QBCore and Qbox**. The framework is detected.
- Place zones where you stand, or aim and click. The preview shows the spot before you place it.
- Markers with E, **ox_target** or **qb-target**. Map blips and NPCs per zone.
- Members keep their grade when you add, remove or reorder grades, also when they are offline.
- Jobs your framework already has (`police` and the like) are only touched after you confirm it.
- A setup check tells you what is missing on your server.
- Menu in English, German, French, Spanish and Portuguese. Plain Lua, no build step.

> **Beta.** The scripts are tested on real FXServers with ESX 1.16, QBCore and Qbox 1.24, and the menu in a browser.
> The test in the game client is not finished yet. Please report what you find under
> [Issues](https://github.com/rpScripts/fivem-jobs-creator/issues).

## Install

1. Download `rps_jobscreator-lite-….zip` from the
   [latest release](https://github.com/rpScripts/fivem-jobs-creator/releases/latest) and put the folder
   `rps_jobscreator` into `resources`.
2. Add this line to `server.cfg`, below your framework, `ox_lib` and `oxmysql`:

   ```cfg
   ensure rps_jobscreator
   ```

3. Restart the server, join and type `/jobscreator`.

The database table is created by itself.

**You need** OneSync, [ox_lib](https://github.com/CommunityOx/ox_lib) and
[oxmysql](https://github.com/CommunityOx/oxmysql). Storage zones need ox_inventory or qb-inventory.

**Who can open it:** everyone with the permission `command.jobscreator`. With `add_ace group.admin command allow` in your
`server.cfg` (the default of FiveM and txAdmin) admins have it already.

## Lite and Pro

| | Lite (free, MIT) | [Pro (beta)](https://rpscripts.net/shop/jobs-creator-pro/?utm_source=github&utm_medium=referral&utm_campaign=jobs-creator) |
|---|:---:|:---:|
| Create, edit and delete jobs and grades in the game | ✓ | ✓ |
| Duty, storage, garage, wardrobe, blips, NPCs | ✓ | ✓ |
| ESX, QBCore, Qbox; marker, ox_target, qb-target | ✓ | ✓ |
| Setup check | ✓ | ✓ |
| Armory, shop, crafting, harvesting, processing, selling, teleport | | ✓ |
| Boss menu with job account, invoices, calls | | ✓ |
| Cuff, escort, search, heal, repair, impound | | ✓ |
| 15 templates, import from the web map editor, export | | ✓ |
| History: the last 20 versions of every job | | ✓ |

Pro reads the same table, so nothing is lost when you switch.

![Crafting recipes in the menu of Pro](docs/pro-zones.png)

Compare both in the [demo](https://jobs-creator.com/demo?utm_source=github&utm_medium=referral&utm_campaign=jobs-creator)
before you decide. No game at hand? The free [map editor](https://rpscripts.net/tools/jobs-creator/?utm_source=github&utm_medium=referral&utm_campaign=jobs-creator)
places zones on a map and builds a finished resource for one job.

## Questions

**Does it change my existing jobs?** Only when you take one over in the menu. If you delete it there later, the job stays
in your framework.

**What happens to players when I delete a job?** Everyone in it becomes unemployed, also players who are offline.

**Can I translate it?** Copy `locales/en.json`, change the texts and set `Config.Locale` in `config.lua`.

## License

[MIT](LICENSE)
