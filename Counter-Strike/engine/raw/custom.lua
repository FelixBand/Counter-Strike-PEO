-- Maps in cstrike/maps that the mod does not come with: an empty chart (the "song" is only the way a map gets started) and a line in a week file of
-- their own, so that Freeplay lists them. Written when a map starts: new maps are in the list the next time Freeplay opens.
runHaxeCode([[
    createCallback('csRawSave', function(folder, file, text) {
        try {
            var FS = game.variables.get('csFS'); var FSFile = game.variables.get('csFile');
            if (!FS.exists(folder)) FS.createDirectory(folder);
            FSFile.saveContent(folder + '/' + file, text);
        } catch (e:Dynamic) { return false; }
        return true;
    });
]])
local WEEK = 'weeks/cstrike-maps.json'
local shipped, chart = getTextFromFile('weeks/cs.json'), getTextFromFile('data/de_dust2/de_dust2.json')
if not shipped or not chart then return {} end
local function save(folder, file, text)
    if not csRawSave(RAW.dir .. folder, file, text) then debugPrint('original files: cannot write ' .. folder .. '/' .. file) end
end

local names, songs = {}, {}
for file, dir in pairs(RAW.list('maps')) do
    local name = string.match(file, '^([%w_%-]+)%.bsp$')            -- (a song's name can hold no more than this)
    name = name and string.lower(name)
    if name and string.sub(dir, 1, #RAW.dir) == RAW.dir and string.find(string.lower(dir), '/cstrike/', 1, true) and not string.find(shipped, '"' .. name .. '"', 1, true) then names[#names + 1] = name end
end
table.sort(names)
for i, name in ipairs(names) do
    local text = string.gsub(chart, 'de_dust2', name)
    if not checkFileExists('data/' .. name .. '/' .. name .. '.json') then      -- (never over a chart somebody made)
        save('data/' .. name, name .. '.json', text)
    end
    songs[i] = '["' .. name .. '", "cstrike", [200, 170, 110]]'
end
-- the maps of Counter-Strike: Source and Half-Life 2 (Counter-Strike/hl2/cstrike/maps, Counter-Strike/hl2/hl2/maps): the song is <map>_source, so that de_dust2 of 1.6 and de_dust2 of Source live next to each other
local ok, found = pcall(function() local S = RAW.module('source') return S.present() and S.maps() or {} end)
if ok then
    local sources = {}
    for _, m in ipairs(found) do
        local name = string.lower(m.name) .. '_source'
        if not sources[name] then
            sources[name] = true
            if not checkFileExists('data/' .. name .. '/' .. name .. '.json') then save('data/' .. name, name .. '.json', (string.gsub(chart, 'de_dust2', name))) end
            songs[#songs + 1] = '["' .. name .. '", "cstrike", [100, 150, 210]]'
        end
    end
else debugPrint('original files: the hl2 folder: ' .. tostring(found)) end
local old = checkFileExists(WEEK) and getTextFromFile(WEEK)
local week = '{"storyName": "Counter-Strike maps", "weekName": "cstrike-maps", "hideStoryMode": true, "hideFreeplay": false, "weekBackground": "black", '
    .. '"startUnlocked": true, "weekCharacters": ["", "", ""], "difficulties": "Normal", "songs": [' .. table.concat(songs, ', ') .. ']}'
if old ~= week and (old or #songs > 0) then save('weeks', 'cstrike-maps.json', week) end
return {}
