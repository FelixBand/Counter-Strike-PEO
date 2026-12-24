-- Force shaders and disable Filter Script Functions for this song.
-- Both settings are restored when the song ends.

local originalShaders = true
local originalFilterScriptFunctions =
    getPropertyFromClass('backend.ClientPrefs', 'data.filterScriptFunctions')

local function setShaderPref(value)
    runHaxeCode('ClientPrefs.data.shaders = ' .. tostring(value) .. ';')
end

local function setFilterScriptFunctions(value)
    setPropertyFromClass(
        'backend.ClientPrefs',
        'data.filterScriptFunctions',
        value
    )
end

-- Force shaders on.
if not shadersEnabled then
    originalShaders = false
    setShaderPref(true)
    shadersEnabled = true

    debugPrint('forceShaders: shaders forced on')
end

-- Disable script function filtering.
if originalFilterScriptFunctions == true then
    setFilterScriptFunctions(false)

    debugPrint('forceShaders: Filter Script Functions disabled')
end

function onCreate()
    setProperty('canSpaceTaunt', false) -- some people have taunt sounds, can be annoying.
    -- Reassert both settings in case something changed them during loading.
    if originalShaders == false then
        setShaderPref(true)
    end

    if originalFilterScriptFunctions == true then
        setFilterScriptFunctions(false)
    end
end

function onDestroy()
    -- Restore the player's original preferences.
    if originalShaders == false then
        setShaderPref(false)
    end

    if originalFilterScriptFunctions == true then
        setFilterScriptFunctions(true)
    end
end