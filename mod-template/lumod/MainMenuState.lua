-- Fetches the Counter-Strike mod when this pack is installed without it.
--
-- "lumod" is built into Psych Online: a Lua file named after a game state (lumod/MainMenuState.lua, lumod/FreeplayState.lua, ...) runs
-- along with that state. Its functions are called before (create) and after (create_post) the state's own functions of that name.
-- This pack is a "runsGlobally" mod, so these files run for every state, whichever mod is the current one.
--
-- The same file is in lumod/MainMenuState.lua, lumod/FreeplayState.lua and lumod/RoomState.lua: the first state you reach asks.
-- (Copy it to another state's name if you want the question there too, for example lumod/FindRoomState.lua.)
--
-- When no installed mod is called "Counter-Strike" (its pack.json says so), Psych Online's own "Do you want to download this mod?" window
-- opens, with the download link of the Counter-Strike mod. Say yes and the mod is installed like any other mod, from the same place a room
-- would have fetched it. Say no and it won't ask again until the game is restarted.
-- Needs a Psych Online with lumod. In one without it these files are never run, and the pack works as before.

local BASE_NAME = 'Counter-Strike'
local BASE_URL = 'https://github.com/FelixBand/Counter-Strike-PEO/releases/download/continuous/Counter-Strike.zip'

function create_post()
    if haxeRun == nil or haxeImport == nil then return end

    haxeImport('flixel.FlxG')
    haxeImport('backend.Mods')
    haxeImport('online.mods.OnlineMods')
    haxeImport('online.substates.RequestSubstate')
    haxeImport('openfl.display.Sprite')

    haxeRun([[
        // asked already in this session? (an empty sprite on the stage is the mark: it stays between states)
        if (FlxG.stage.getChildByName('cs_base_asked') != null) return;

        var found = false;
        for (dir in Mods.getModDirectories()) {
            var pack = Mods.getPack(dir);
            if (pack != null && pack.name == ']] .. BASE_NAME .. [[') { found = true; break; }
        }
        if (found) return;

        var mark = new Sprite();
        mark.name = 'cs_base_asked';
        FlxG.stage.addChild(mark);

        RequestSubstate.requestDownload(']] .. BASE_URL .. [[',
            'This mod needs the Counter-Strike mod to run. Do you want to download it?',
            function(name) { FlxG.stage.removeChild(mark); });
    ]])
end
