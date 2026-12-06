#!/bin/zsh
set -euo pipefail

project_dir=${0:A:h:h:h}
renderer="$(brew --prefix librsvg)/bin/rsvg-convert"
python="${PYTHON3:-/usr/local/bin/python3}"
"$python" "$project_dir/Resources/Icons/render-brand-action.py"
"$renderer" --width 1024 --height 1024 --output "$project_dir/Resources/Icons/Rendered/brand-action.png" "$project_dir/Resources/Icons/Source/BrandAction.svg"
"$renderer" --width 1024 --height 1024 --output "$project_dir/Resources/Icons/Rendered/brand-action-dark.png" "$project_dir/Resources/Icons/Source/dark/BrandAction.svg"
