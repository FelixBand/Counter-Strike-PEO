-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- The in-game chat: make it exist (also offline), keep it above the game view, and catch our own /commands.
COMMANDS = 'help noclip god pos kill restart bot_add bot_kick bot_stop bot_status endround lobby leave sv_cheats sky mouse lightmap exposure bot_difficulty bot_info mp_maxrounds mp_winlimit mp_timelimit mp_roundtime mp_freezetime mp_startmoney money give endmatch'
function setupChat()
    addHaxeLibrary('ChatBox', 'online.objects')
    addHaxeLibrary('SideUI', 'online.gui.sidebar')
    runHaxeCode([[
        try {
            var c = ChatBox.instance;
            if (c == null) {
                c = new ChatBox(game.camOther, 100);
                game.add(c);
                game.chatBox = c;
            }
            game.remove(c, true);
            game.add(c);
            c.cameras = [game.camOther];
            c.y -= 66;
            var input = c.typeText;
            var original = input.callback;
            input.callback = function(text, action) {
                if (action == 'enter' && text.charAt(0) == '/') {
                    var name = text.substr(1).split(' ')[0].toLowerCase();
                    if (']] .. COMMANDS .. [['.split(' ').indexOf(name) >= 0) {
                        game.variables.set('csCommand', text.substr(1));
                        input.text = '';
                        input.hasFocus = false;
                        c.nextFocused = false;
                        return;
                    }
                }
                original(text, action);
            };
            createCallback('csChatOpen', function() {
                var box = ChatBox.instance;
                return (box != null && box.focused) || (SideUI.instance != null && SideUI.instance.active);
            });
            createCallback('csSay', function(line:String) { ChatBox.addMessage(line, true); });
            game.variables.set('csChatStatus', 'ok');
        } catch (e:Dynamic) {
            game.variables.set('csChatStatus', Std.string(e));
        }
    ]])
    local status = getVar('csChatStatus')
    debugPrint('chat commands: ' .. tostring(status))
end

function say(line)
    if type(_G.csSay) == 'function' then csSay(line) else pushFeed(line) end
end

function runCommand(text)
    local words = {}
    for w in string.gmatch(text, '%S+') do table.insert(words, string.lower(w)) end
    local cmd, arg = words[1], words[2]
    local allowed = not online or CHEATS.on
    local function needCheats()
        if not allowed then say('Cheats are off. The host can type /sv_cheats 1') end
        return not allowed
    end
    local function needBotAuthority()
        if online and authoritySid() ~= meSid then say('Only the host can manage bots') return false end
        return true
    end
    if cmd == 'help' then
        say('bots (host): /bot_add [count] [ct|t]  /bot_kick [ct|t|all]  /bot_stop [0|1]  /bot_status  /bot_difficulty 0-3  /bot_info')
        say('/noclip  /god  /kill  /pos  /restart  /sv_cheats 0|1  /money N  /give <weapon>')
        say('match (host): /mp_maxrounds N  /mp_winlimit N  /mp_timelimit MIN  /mp_roundtime SEC  /mp_freezetime SEC  /mp_startmoney N  /endmatch  (0 = no limit)')
        say('graphics: /lightmap 0|1  /exposure TEXTURE_GAIN LIGHTMAP_GAIN (default 1.00 1.75)')
    elseif cmd == 'sky' then
        if BSP then BSP.sky(arg == '1') say('sky polygons ' .. (arg == '1' and 'ON' or 'OFF')) end
    elseif cmd == 'mouse' then                              -- debugging: give the pointer back (arrow keys still turn)
        CHEATS.freeMouse = arg ~= '0' and not CHEATS.freeMouse
        if arg == '1' then CHEATS.freeMouse = true end
        runHaxeCode("game.variables.set('csFree', " .. (CHEATS.freeMouse and 'true' or 'false') .. "); FlxG.mouse.visible = " .. (CHEATS.freeMouse and 'true' or 'false') .. ";")
        say('mouse capture ' .. (CHEATS.freeMouse and 'OFF (pointer free)' or 'ON'))
    elseif cmd == 'lightmap' then                           -- debugging: the lightmap layer of the map (on by default)
        if BSP and BSP.lightmap then BSP.lightmap(arg ~= '0') say('lightmaps ' .. (arg ~= '0' and 'ON' or 'OFF')) end
    elseif cmd == 'exposure' then                          -- independently tune texture and lightmap gains
        local tex, light = tonumber(words[2]), tonumber(words[3])
        if not tex or not light or tex < 0 or tex > 4 or light < 0 or light > 4 then
            say('Usage: /exposure TEXTURE_GAIN LIGHTMAP_GAIN (each 0-4)')
            return
        end
        if BSP and BSP.exposure and BSP.exposure(tex, light) then
            say(string.format('exposure: texture %.2f, lightmap %.2f', tex, light))
        else
            say('This map has no lightmap material')
        end
    elseif cmd == 'pos' then
        say(string.format('position %d %d %d   facing %d', floor(me.x), floor(me.y), floor(me.jumpZ), floor(math.deg(me.ang))))
    elseif cmd == 'kill' then
        if me.alive then die(me, me.sid, 0, false) end
    elseif cmd == 'sv_cheats' then
        if online and authoritySid() ~= meSid then say('Only the host can change sv_cheats') return end
        CHEATS.on = arg == '1'
        if not CHEATS.on then CHEATS.noclip, CHEATS.god = false, false end
        net('C|' .. (CHEATS.on and 1 or 0))
        say('sv_cheats ' .. (CHEATS.on and 1 or 0))
    elseif cmd == 'noclip' then
        if needCheats() then return end
        CHEATS.noclip = not CHEATS.noclip
        say('noclip ' .. (CHEATS.noclip and 'ON (SPACE up, CTRL down, SHIFT slow)' or 'OFF'))
    elseif cmd == 'god' then
        if needCheats() then return end
        CHEATS.god = not CHEATS.god
        say('godmode ' .. (CHEATS.god and 'ON' or 'OFF'))
    elseif cmd == 'restart' then
        if online and authoritySid() ~= meSid then say('Only the host can restart') return end
        game.scoreT, game.scoreCT = 0, 0
        setPhase(PH_FREEZE, game.round + 1)
    elseif cmd == 'mp_maxrounds' or cmd == 'mp_winlimit' or cmd == 'mp_timelimit' or cmd == 'mp_roundtime' or cmd == 'mp_freezetime'
        or cmd == 'mp_startmoney' then
        if online and authoritySid() ~= meSid then say('Only the host can change match rules') return end
        local v = tonumber(arg)
        local key = ({ mp_maxrounds = 'maxRounds', mp_winlimit = 'winLimit', mp_timelimit = 'timeLimit', mp_roundtime = 'round',
            mp_freezetime = 'freeze', mp_startmoney = 'startMoney' })[cmd]
        if not v then say(cmd .. ' = ' .. CFG[key]) return end
        CFG[key] = max(0, floor(v))
        if CFG.round < 10 then CFG.round = 10 end
        say(cmd .. ' set to ' .. CFG[key])
        net(string.format('M|%d|%d|%d|%d|%d|%d', CFG.freeze, CFG.round, CFG.maxRounds, CFG.winLimit, CFG.timeLimit, CFG.startMoney))
    elseif cmd == 'endround' then
        if online and authoritySid() ~= meSid then
            say('Only the host can end the round')
            return
        end
        if game.phase ~= PH_LIVE then
            say('There is no active round to end')
            return
        end
        -- End the current round without awarding either team a point.
        setPhase(PH_FREEZE, game.round + 1)

    elseif cmd == 'lobby' or cmd == 'leave' then
        if not online then
            say('You are not in an online room')
            return
        end
        say('Leaving match...')
        if type(_G.arenaLeave) == 'function' then
            arenaLeave()
        end

    elseif cmd == 'endmatch' then
        if online and authoritySid() ~= meSid then say('Only the host can end the match') return end
        setPhase(PH_MATCH, game.round, game.scoreT > game.scoreCT and 0 or 1, '')
    elseif cmd == 'money' then
        if needCheats() then return end
        me.money = min(MAX_MONEY, tonumber(arg) or MAX_MONEY)
        say('money $' .. floor(me.money))
    elseif cmd == 'give' then
        if needCheats() then return end
        local want
        for id, w in ipairs(weapons) do if not w.hidden and (w.key == arg or string.lower(w.name) == arg) then want = id end end
        if not want then say('weapons: usp glock18 deagle ak47 m4a1 mp5 m3 awp knife hegrenade flashbang smokegrenade') return end
        if giveWeapon(me, want) then deploy(want) say('gave ' .. weapons[want].name) else say('cannot carry more') end
    elseif cmd == 'bot_add' and not BSP.hasNav then
        say('This map has no nav mesh (.nav), so bots cannot walk it. Convert it with its .nav file to use bots.')
    elseif cmd == 'bot_add' then
        if not needBotAuthority() then return end
        local count, teamArg = 1, words[2]
        local requested = tonumber(words[2])
        if requested then count, teamArg = requested, words[3] end
        if count < 1 or count > MAX_BOTS or count % 1 ~= 0 then
            say('Usage: /bot_add [count] [ct|t] (max ' .. MAX_BOTS .. ' bots)')
            return
        end
        local team
        if teamArg == 'ct' or teamArg == '1' then team = 1
        elseif teamArg == 't' or teamArg == '0' then team = 0
        elseif teamArg ~= nil and teamArg ~= 'auto' then
            say('Usage: /bot_add [count] [ct|t]')
            return
        end
        local added = min(count, MAX_BOTS - botCount())
        if added < 1 then say('Bot limit reached (' .. MAX_BOTS .. ')') return end
        for _ = 1, added do createBot(team or autoBotTeam()) end
        broadcastBots()
        say('Added ' .. added .. (added == 1 and ' bot' or ' bots'))
    elseif cmd == 'bot_kick' then
        if not needBotAuthority() then return end
        local teamArg = words[2]
        local team
        if teamArg == 'ct' or teamArg == '1' then team = 1
        elseif teamArg == 't' or teamArg == '0' then team = 0
        elseif teamArg ~= nil and teamArg ~= 'all' then
            say('Usage: /bot_kick [ct|t|all]')
            return
        end
        local removed = kickBots(team)
        broadcastBots()
        say('Removed ' .. removed .. (removed == 1 and ' bot' or ' bots'))
    elseif cmd == 'bot_status' then
        local ct, t = 0, 0
        for _, s in ipairs(order) do
            if s.isBot then
                if s.team == 1 then ct = ct + 1 else t = t + 1 end
            end
        end
        say(string.format('Bots: CT %d, T %d (total %d/%d, %s)', ct, t, ct + t, MAX_BOTS,
            CHEATS.botStop and 'stopped' or 'moving'))
    elseif cmd == 'bot_difficulty' then
        if not needBotAuthority() then return end
        local v = tonumber(arg)
        if v and v >= 0 and v <= 3 then
            AI.difficulty = floor(v)
            for _, s in ipairs(order) do if s.isBot then s.skill = nil end end
            say('bot difficulty ' .. AI.difficulty .. ' (0 easy, 1 normal, 2 hard, 3 expert): applies from the next round')
        else say('bot_difficulty is ' .. AI.difficulty .. ': use 0, 1, 2 or 3') end
    elseif cmd == 'bot_info' then
        for _, l in ipairs(AI.describe()) do say(l) end
    elseif cmd == 'bot_stop' then
        if not needBotAuthority() then return end
        if arg == nil then CHEATS.botStop = not CHEATS.botStop
        elseif arg == '0' then CHEATS.botStop = false
        elseif arg == '1' then CHEATS.botStop = true
        else say('Usage: /bot_stop [0|1]') return end
        broadcastBots()
        say('bots ' .. (CHEATS.botStop and 'stopped' or 'moving'))
    end
end

ENDING = false
-- BEGIN SILENT PLACEHOLDER MUSIC
-- Psych calls onSongStart immediately after PlayState.startSong() creates/starts
-- FlxG.sound.music. Muting this global channel silences a stale menu track when
-- the song's Inst asset is absent; weapon/UI sound effects use separate channels.
function onSongStart()
    runHaxeCode("if (FlxG.sound.music != null) FlxG.sound.music.volume = 0;")
end
-- END SILENT PLACEHOLDER MUSIC

function keepMusicGoing(dt)
    timers.music = (timers.music or 0) + dt
    if timers.music < 1 then return end
    timers.music = 0
    if ENDING then return end
    runHaxeCode("if (FlxG.sound.music != null) { FlxG.sound.music.volume = 0; FlxG.sound.music.looped = true; FlxG.sound.music.onComplete = null; }")
end

function updateChat()
    if not CHEATS.chatReady then
        CHEATS.chatReady = true                              -- done on the first frame, after our HUD exists
        setupChat()
    end
    local open = type(_G.csChatOpen) == 'function' and csChatOpen() == true
    if CHEATS.typing and not open then runHaxeCode("game.variables.remove('csLX'); game.variables.remove('csWait');") end
    CHEATS.typing = open
    local cmd = getVar('csCommand')
    if type(cmd) == 'string' and cmd ~= '' then
        setVar('csCommand', '')
        runCommand(cmd)
    end
end
