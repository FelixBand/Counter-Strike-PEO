BREACHLINE 3D - an original first-person team shooter for Psych Online

Install: put the "Breachline 3D" folder into your Psych Online "mods" folder, then play the song "Breachline".
         "Shaders" must be ON in the options: the whole 3D view is one fragment shader (shaders/cs3d.frag).
Teams:   BF side = Defenders (blue), Opponent side = Raiders (orange). Each team needs at least one player.
         Alone in a room (or offline) you play as a Defender with 2 bots against 3 Raider bots.

Controls: WASD move - mouse look (arrow keys turn too) - click shoot (rifle: hold) - E arm / disarm the charge
          1-4 choose weapon (sidearm / carbine / scattergun / longshot) during the 4 s before each round
Rules:   Raiders arm the charge on site A (Furnace) or B (Dock): stand inside the marked ring and hold E for 3 s.
         Defenders disarm it (hold E next to it for 5 s). A round ends when a team is eliminated, the charge detonates / is
         disarmed, or time runs out. First team to 6 rounds wins. Dead players spectate their team.

Files:   data/breachline/script.lua - game logic and networking (the map is at the top)
         shaders/cs3d.frag          - the 3D renderer
         images/bl_map.png          - the map as a texture for the shader (R = wall height, G = material, B = baked light)
