#!/usr/bin/env bash
BSPS="/media/felix/Local Disk/Games/Counter-Strike/cstrike"        # quote it, spaces are fine now
WADS=("/media/felix/Local Disk/Games/Counter-Strike/valve" "/media/felix/Local Disk/Games/Counter-Strike/cstrike")   # every folder that has .wad files; cstrike has the cs_/ts/chateau WADs

wadargs=()
while IFS= read -r -d '' w; do wadargs+=(--wad "$w"); done < <(find "${WADS[@]}" -iname '*.wad' -print0)

for m in as_oilrig cs_estate cs_militia cs_siege de_aztec de_chateau de_piranesi de_survivor de_torn; do
  echo "== $m"
  bsp=$(find "$BSPS" -name "$m.bsp" | head -1)
  [ -n "$bsp" ] || { echo "   $m.bsp not found, skipped"; continue; }
  python3 dev-tools/bsp2port.py "$bsp" --graphics-only --pages 6 "${wadargs[@]}"
done