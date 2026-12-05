#!/usr/bin/env bash
# Set a random wallpaper from ~/Pictures/wallpaper (searched recursively).
# Run every minute by change-wallpaper.timer.
#
# Under Cinnamon (PC B): store it in Cinnamon's own background setting, so Cinnamon
# draws it and remembers it across logins (feh's root-window image would be
# painted over by Cinnamon's background).
# Anywhere else (e.g. dwm): set it with feh.

dir="$HOME/Pictures/wallpaper"

img=$(find -L "$dir" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | shuf -n 1)
if [ -z "$img" ]; then
    echo "no images found in $dir" >&2
    exit 1
fi

if pgrep -u "$USER" -x cinnamon >/dev/null; then
    uri="file://$img"
    uri=${uri//\'/\\\'}   # escape single quotes for the GVariant string
    exec gsettings set org.cinnamon.desktop.background picture-uri-list \
        "[{'picture-uri': <'$uri'>, 'picture-options': <'zoom'>, 'color-shading-type': <'solid'>, 'primary-color': <'#000000'>, 'secondary-color': <'#000000'>}]"
fi

command -v feh >/dev/null 2>&1 || { echo "feh not found" >&2; exit 1; }
exec feh --bg-fill "$img"
