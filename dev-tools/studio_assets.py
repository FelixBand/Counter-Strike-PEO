"""Files the app needs that normally come from mod-template/, kept inside the code so a stand-alone build (PyInstaller) needs no data files.

LOADER is mod-template/data/my_map/load-cs.lua, written into every map of a pack. ICON is mod-template/images/icons/icon-hlmod.png (base64).
LUMOD is mod-template/lumod/MainMenuState.lua, written (as MainMenuState, FreeplayState and RoomState) into every pack: it offers to download the Counter-Strike mod.
If you change either file in mod-template, paste the new one here: `python dev-tools/studio.py doctor` says when they differ.
"""
LOADER = r'''-- Counter-Strike map pack loader. The same file for every map: data/<map>/load-cs.lua.
--
-- A map pack is a mod of its own, but the game itself (scripts, sounds, models, shaders) lives in the Counter-Strike mod. When a song
-- of the pack starts, the PACK is the current mod, so this script
--   1. finds the Counter-Strike mod (the mod folder that has scripts/counter-strike.lua),
--   2. keeps this pack reachable as a global mod, and tells the game its name: the map is <pack>/cstrike/maps/<map>.bsp,
--   3. makes Counter-Strike the current mod and starts its game script. The map is picked by the song's name.
-- It never reads or writes a file. All it does is change which mod is the current one until the song ends.

local GAME = 'scripts/counter-strike.lua'
local pack = currentModDirectory

local function fail(msg) debugPrint('Map pack "' .. tostring(pack) .. '": ' .. msg, 'RED') end
local function esc(s) return (tostring(s):gsub('\\', '\\\\'):gsub("'", "\\'")) end
local function hasGame(mod) return checkFileExists('mods/' .. mod .. '/' .. GAME, true) end

local game
addHaxeLibrary('Mods', 'backend')
if hasGame('Counter-Strike') then
    game = 'Counter-Strike'
else
    runHaxeCode("game.variables.set('csModList', Mods.getModDirectories().join('|'));")      -- (what the code returns doesn't reach Lua)
    for mod in string.gmatch(tostring(getVar('csModList') or ''), '[^|]+') do
        if hasGame(mod) then game = mod break end
    end
end
if not game then
    fail('the Counter-Strike mod is not installed (no mods/<folder>/' .. GAME .. ').')
    return
end

if game ~= pack then
    runHaxeCode("var g = Mods.getGlobalMods(); if (g.indexOf('" .. esc(pack) .. "') < 0) g.push('" .. esc(pack) .. "');")
    setPropertyFromClass('backend.Mods', 'currentModDirectory', game)
    if getPropertyFromClass('backend.Mods', 'currentModDirectory') ~= game then
        runHaxeCode("Mods.currentModDirectory = '" .. esc(game) .. "';")
    end
    if getPropertyFromClass('backend.Mods', 'currentModDirectory') ~= game then
        fail('could not switch to the Counter-Strike mod.')
        return
    end
end

if game ~= pack then                                       -- (Counter-Strike's own scripts/ folder only loads for its own songs)
    setVar('csPack', pack)                                 -- (engine/raw.lua)
    addLuaScript('scripts/forceSettings')
    addLuaScript('scripts/counter-strike')
end

function onDestroy()
    if game ~= pack then setPropertyFromClass('backend.Mods', 'currentModDirectory', pack) end
end
'''

LUMOD = r'''-- Fetches the Counter-Strike mod when this pack is installed without it.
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
'''

LUMOD_SKINS = r'''-- The skins screen of Psych Online, made into a model screen for Counter-Strike.
--
-- "lumod" is built into Psych Online: a Lua file named after a game state runs along with that state, and create_post() runs when the state is made.
-- The screen of the character skins is covered by a plain menu of the player models: Terrorists on the left, Counter-Terrorists on the right.
-- Up/Down choose, Left/Right change the side, Enter wears the model, Backspace/Delete goes back to the default model of that side, Esc leaves.
-- The choice goes into the save `counterStrikeModel` (t, ct), which the game reads when a match begins (engine/models.lua), and the game sends
-- it to the others in the room.
--
-- What it lists: every line of every mod's data/models.txt and data/models_found.txt, as  name|side|title  (side: T, CT or ANY).
-- data/models.txt is for you to write (an addon pack lists its own models there); data/models_found.txt is what the game finds by itself in the
-- models/player/ folders (cstrike, valve, and the same folders of the other mods) each time a match starts.
-- Only when the Counter-Strike mod is installed and has models to list; otherwise the skins screen stays as it is. Needs a Psych Online with lumod.
-- This file is also in the addon template (mod-template/lumod/SkinsState.lua), so that it works whichever mod is the current one.

function create_post()
    if haxeRun == nil or haxeImport == nil then return end

    -- (an import that is not there stops that one only; the menu itself reports what it misses)
    for _, class in ipairs({
        'flixel.FlxG',
        'flixel.FlxSubState',
        'flixel.util.FlxSave',
        'backend.Mods',
        'backend.Paths',
        'backend.CoolUtil',
        'psychlua.LuaUtils',
        'openfl.display.Sprite',
        'openfl.display.Bitmap',
        'openfl.text.TextField',
        'openfl.text.TextFormat',
        'openfl.utils.Assets',
        'states.FreeplayState',
        'states.MainMenuState',
        'online.states.OnlineOptionsState',
        'online.states.RoomState',
        'online.states.SkinsState',
    }) do pcall(haxeImport, class) end

    haxeRun([==[
      try {
        if (FlxG.stage.getChildByName('cs_model_menu') != null) return;
        var state = FlxG.state;

        // ---- is the mod there, and what models does it list?
        var found = false;
        var csDir = null;
        for (dir in Mods.getModDirectories()) {
            var pack = Mods.getPack(dir);
            if (pack != null && pack.name == 'Counter-Strike') { found = true; csDir = dir; break; }
        }
        if (!found) return;
        var hd = false;                      // the "HD Models" setting of the mod: its previews are the <name>_hd.png ones
        try { hd = LuaUtils.getModSetting('hd', csDir) == true; } catch (e:Dynamic) {}

        var models = [];
        var seen = [];
        var keepDir = Mods.currentModDirectory;
        for (dir in Mods.getModDirectories()) {
            Mods.currentModDirectory = dir;
            for (file in ['data/models.txt', 'data/models_found.txt']) {
                var text = Paths.getTextFromFile(file);
                if (text == null) continue;
                for (raw in text.split('\n')) {
                    var line = StringTools.trim(raw);
                    if (line.length == 0 || line.charAt(0) == '#') continue;
                    var part = line.split('|');
                    var name = StringTools.trim(part[0]).toLowerCase();
                    if (name == '' || seen.indexOf(name) >= 0) continue;
                    seen.push(name);
                    var side = part.length > 1 ? StringTools.trim(part[1]).toLowerCase() : 'any';
                    if (side != 't' && side != 'ct') side = 'any';
                    models.push({ name: name, side: side, title: part.length > 2 ? StringTools.trim(part[2]) : name });
                }
            }
        }
        Mods.currentModDirectory = keepDir;
        if (models.length == 0) return;

        // ---- what is worn now
        var save = new FlxSave();
        save.bind('counterStrikeModel', CoolUtil.getSavePath('ShadowMario') + '/psychenginemods');
        var worn = [Reflect.field(save.data, 't'), Reflect.field(save.data, 'ct')];

        // the two columns: the models of the side; who chose nothing wears the default one
        var defaults = ['guerilla', 'gign'];
        var stock = ['terror', 'leet', 'arctic', 'guerilla', 'militia', 'urban', 'gsg9', 'sas', 'gign', 'spetsnaz'];     // (the others can be worn in the sandbox only)
        var cols = [[], []];
        for (m in models) {
            if (m.side != 'ct') cols[0].push(m);
            if (m.side != 't') cols[1].push(m);
        }
        var cursor = [0, 0];
        for (c in 0...2) {
            var want = (worn[c] == null || worn[c] == '') ? defaults[c] : worn[c];
            for (i in 0...cols[c].length) if (cols[c][i].name == want) cursor[c] = i;
        }
        var side = 0;

        // ---- the screen
        var W = FlxG.stage.stageWidth;
        var H = FlxG.stage.stageHeight;
        var size = Std.int(Math.max(16, Math.min(30, H / 26)));
        var fontName = null;
        try { fontName = Assets.getFont(Paths.font('vcr.ttf')).fontName; } catch (e:Dynamic) {}

        var root = new Sprite();
        root.name = 'cs_model_menu';
        root.graphics.beginFill(0x222222, 1);
        root.graphics.drawRect(0, 0, W, H);
        root.graphics.endFill();

        function field(x, y, w, px, color) {
            var tf = new TextField();
            tf.selectable = false;
            tf.mouseEnabled = false;
            tf.multiline = true;
            tf.wordWrap = false;
            tf.x = x; tf.y = y; tf.width = w; tf.height = H;
            tf.defaultTextFormat = new TextFormat(fontName, px, color);
            root.addChild(tf);
            return tf;
        }
        var title = field(W * 0.08, H * 0.07, W * 0.84, Std.int(size * 1.5), 0xFFFFFF);
        title.text = 'COUNTER-STRIKE   MODEL';
        var heads = [field(W * 0.06, H * 0.20, W * 0.28, size, 0xFF8C28), field(W * 0.32, H * 0.20, W * 0.30, size, 0xFF8C28)];
        heads[0].text = 'TERRORISTS';
        heads[1].text = 'COUNTER-TERR.';
        var lists = [field(W * 0.06, H * 0.27, W * 0.26, size, 0xBBBBBB), field(W * 0.32, H * 0.27, W * 0.28, size, 0xBBBBBB)];
        var hint = field(W * 0.08, H * 0.90, W * 0.84, Std.int(size * 0.8), 0x888888);
        hint.text = 'UP / DOWN choose     LEFT / RIGHT side     ENTER wear     BACKSPACE default     ESC back';

        // the preview: images/modelstill/<name>.png of any mod is a picture of the model from the front (the game draws them when a match starts: engine/raw/preview.lua)
        var panelX = W * 0.64;
        var panelW = W * 0.30;
        var panelY = H * 0.17;
        var panelH = H * 0.70;
        root.graphics.beginFill(0x15171C, 1);
        root.graphics.drawRect(panelX, panelY, panelW, panelH);
        root.graphics.endFill();
        var caption = field(panelX, panelY + panelH - size * 1.8, panelW, Std.int(size * 0.8), 0x888888);
        caption.text = '';
        var shown = null;                    // the bitmap on show
        var shownName = null;
        var cacheName = [];
        var cacheGraphic = [];
        function previewOf(name) {
            var at = cacheName.indexOf(name);
            if (at >= 0) return cacheGraphic[at];
            var graphic = null;
            var keep = Mods.currentModDirectory;
            for (dir in Mods.getModDirectories()) {
                if (graphic != null) break;
                Mods.currentModDirectory = dir;
                for (pic in (hd ? [name + '_hd', name] : [name])) {
                    if (graphic != null) break;
                    try { graphic = Paths.image('modelstill/' + pic, null, false); } catch (e:Dynamic) {}
                    if (graphic == null) { try { graphic = Paths.image('modelstill/' + pic); } catch (e:Dynamic) {} }
                }
            }
            Mods.currentModDirectory = keep;
            if (graphic != null) { cacheName.push(name); cacheGraphic.push(graphic); }   // (a missing one is looked for again: a match may have made it)
            return graphic;
        }
        function showPreviewNow() {
            var item = cols[side][cursor[side]];
            var name = item.name;
            if (name == shownName) return;
            shownName = name;
            if (shown != null) { root.removeChild(shown); shown = null; }
            caption.text = item.title;
            var graphic = previewOf(name);
            if (graphic == null || graphic.bitmap == null) { caption.text = item.title + '   (no preview yet: it is drawn when a match starts)'; shownName = null; return; }
            shown = new Bitmap(graphic.bitmap);
            shown.smoothing = true;
            var k = Math.min(panelW / graphic.bitmap.width, (panelH - size * 2.5) / graphic.bitmap.height);
            shown.scaleX = k; shown.scaleY = k;
            shown.x = panelX + (panelW - graphic.bitmap.width * k) / 2;
            shown.y = panelY + (panelH - size * 2.5 - graphic.bitmap.height * k) / 2;
            root.addChild(shown);
        }
        function showPreview() {
            try { showPreviewNow(); } catch (e:Dynamic) { caption.text = 'preview: ' + Std.string(e); }
        }

        var visible = Std.int(Math.max(4, (H * 0.60) / (size * 1.45)));
        function draw() {
            for (c in 0...2) {
                var list = cols[c];
                var top = Std.int(Math.max(0, Math.min(list.length - visible, cursor[c] - visible / 2)));
                var text = '';
                var marks = [];
                for (i in top...Std.int(Math.min(list.length, top + visible))) {
                    var here = (c == side && i == cursor[c]);
                    var mine = list[i].name == ((worn[c] == null || worn[c] == '') ? defaults[c] : worn[c]);
                    var row = (here ? '> ' : '  ') + list[i].title + (list[i].name == defaults[c] ? ' (default)' : '') + (stock.indexOf(list[i].name) < 0 ? '  [sandbox]' : '') + (mine ? '   *' : '');
                    marks.push({ lo: text.length, hi: text.length + row.length, here: here, mine: mine });
                    text += row + '\n';
                }
                lists[c].text = text;
                for (m in marks) lists[c].setTextFormat(new TextFormat(fontName, size, m.here ? 0xFFFFFF : (m.mine ? 0xFF8C28 : 0x999999)), m.lo, m.hi);
                heads[c].alpha = (c == side) ? 1 : 0.45;
            }
            showPreview();
        }
        draw();

        // ---- going back: the way the skins screen itself does (it fades, and the music comes back)
        var backTo = Std.string(Reflect.field(SkinsState, 'backClass'));
        function previous() {
            if (backTo.indexOf('OnlineOptionsState') >= 0) return new OnlineOptionsState();
            if (backTo.indexOf('RoomState') >= 0) return new RoomState();
            if (backTo.indexOf('MainMenuState') >= 0) return new MainMenuState();
            return new FreeplayState();
        }
        var blocker = new FlxSubState();           // (while it is open the skins screen does not run: it would answer the same keys)

        var tick = null;
        function leave() {
            FlxG.signals.postUpdate.remove(tick);
            FlxG.stage.removeChild(root);
            state.closeSubState();
            try { state.switchState(previous); } catch (e:Dynamic) { FlxG.switchState(previous); }
        }
        function sound(name) { try { FlxG.sound.play(Paths.sound(name)); } catch (e:Dynamic) {} }
        function wear() {
            var chosen = cols[side][cursor[side]].name;
            worn[side] = chosen;
            Reflect.setField(save.data, side == 0 ? 't' : 'ct', chosen);
            Reflect.setField(save.data, 'asked', 1);
            save.flush();
            sound('confirmMenu');
            draw();
        }
        tick = function() {
            var key = FlxG.keys.justPressed;
            if (key.UP || key.W) { cursor[side] = (cursor[side] + cols[side].length - 1) % cols[side].length; sound('scrollMenu'); draw(); }
            if (key.DOWN || key.S) { cursor[side] = (cursor[side] + 1) % cols[side].length; sound('scrollMenu'); draw(); }
            if (key.LEFT || key.A) { side = 0; sound('scrollMenu'); draw(); }
            if (key.RIGHT || key.D) { side = 1; sound('scrollMenu'); draw(); }
            if (key.ENTER || key.SPACE) wear();
            if (key.BACKSPACE || key.DELETE) { for (i in 0...cols[side].length) if (cols[side][i].name == defaults[side]) cursor[side] = i; wear(); }
            if (key.ESCAPE) leave();
        };
        // only now is anything of it seen: when something above fails, the skins screen stays as it was
        FlxG.stage.addChild(root);
        state.openSubState(blocker);
        FlxG.signals.postUpdate.add(tick);
      } catch (e:Dynamic) {
        trace('[Counter-Strike model menu] ' + Std.string(e));
        var cover = FlxG.stage.getChildByName('cs_model_menu');
        if (cover != null) FlxG.stage.removeChild(cover);
      }
    ]==])
end
'''

ICON = (
    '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'
)
