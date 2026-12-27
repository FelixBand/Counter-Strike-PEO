-- An example weapon for a map pack. It only exists in a map whose data/<map>/map.txt lists it:
--
--     @weapons
--     weapons/ak_rapid
--
-- (one path per line, no .lua). `base` copies everything you leave out from a stock weapon, models and animations included.
-- Fields: see Counter-Strike/engine/weapons.lua. Return one weapon, or a list of them.
return {
    key = 'ak_rapid',            -- lowercase letters, digits and _ ; also what /give takes
    name = 'AK-47 Rapid',
    base = 'ak47',
    cycle = 0.05,                -- seconds between shots
    damage = 24,
    price = 3000,
    buy = 'Rifles',              -- the buy menu page (a new name makes a new page)
}
