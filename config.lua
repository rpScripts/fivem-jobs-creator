Config = {}

-- Language of the menu and all messages: en, de, fr, es or pt. Texts live in locales/<language>.json.
Config.Locale = 'en'

-- Opens the creator. Allowed for everyone with the ACE permission command.<this name>; admins with
-- `add_ace group.admin command allow` (the FiveM and txAdmin default) have it already.
Config.Command = 'jobscreator'

Config.DrawDistance = 10.0 -- markers are drawn within this many metres
Config.InteractDistance = 1.5 -- used when a zone has no radius of its own
Config.PedDistance = 50.0 -- NPCs exist only while a player is this close

-- Money symbol in messages: %s is the amount.
Config.Money = '$%s'
