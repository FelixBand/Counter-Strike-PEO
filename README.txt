A Counter-Strike 1.6 clone built entirely in Psych Online.

Controls
WASD: move
Space: jump (during live rounds)
Mouse: aim
Left click: fire
R: reload
E: arm or disarm the charge
1-4: choose USP, AK-47, M3, or AWP

Online rounds support 1v1 and larger lobbies. Room members are registered
from the lobby roster at startup, so a round can detect both teams before
the first position update arrives. Offline play and solo rooms still fill
the teams with bots.

Player characters and first-person weapons are rendered from converted
GoldSrc triangle meshes and original model textures in the runtime shader.
The mesh data comes from the Guerilla and GIGN player models and the USP,
AK-47, M3, and AWP view models. Weapon idle, firing, draw, and reload poses
are sampled from the original GoldSrc sequences and interpolated on the GPU.
The first-person weapons use GoldSrc's negative-Y forward axis to face
downrange, and their animated mesh traces are restricted to generated
screen-space bounds. Press Q during play to cycle Low, Balanced, and High
render detail. Low uses a single weapon animation sample and substitutes
simple character shapes beyond short range; High keeps the original character
meshes visible farther away.
Reloading uses original OGG-converted weapon sounds, magazine and reserve ammo,
and the M3 reloads one shell at a time. Shots use immediate hitscan collision
and short, thin tracers instead of visible projectile orbs. Vertical look is
limited to 89.9 degrees to avoid a singular straight-up ray.

Player walk/jump skeletal animation, exact GoldSrc recoil and spread patterns,
head/body hitboxes, armor, and GoldSrc BSP conversion are not implemented.
Current damage collision uses a simplified
vertical player capsule, with pitch affecting whether a shot crosses its
height.
bl_map.png remains the raycaster's map/material data texture.

Gunfire, footsteps, and jumps use OGG versions of the supplied Counter-Strike
WAV clips. Reload and weapon-manipulation sounds are also OGG conversions of
the supplied game audio. Psych Engine's runtime audio files are OGG; source
WAVs remain in the game installation and are not needed at runtime.

To regenerate weapon animation data, run
dev-tools/export_goldsrc_weapon_animations.py with Blender and set
GOLDSRC_MDL_IMPORTER to the GoldSrc MDL importer's src parent directory. The
base model-data manifest must be present at %TEMP%\goldsrc_mesh_manifest.json.
The exporter writes view-model screen bounds to its manifest; keep the matching
weaponScreenBounds values in data/counter-strike/script.lua in sync when
regenerating the mesh data.

Reusable model and audio preparation scripts are documented in
dev-tools/README.md. They read assets from a local Counter-Strike installation
and do not place source game assets inside dev-tools/.
