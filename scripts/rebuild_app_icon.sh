#!/bin/bash
# Package the approved Akış artwork without resampling or changing its design.
set -euo pipefail
cd "$(dirname "$0")/.."
cmp Resources/AppIcon_1024.png Resources/Akis.iconset/icon_512x512@2x.png
iconutil -c icns Resources/Akis.iconset -o Resources/AppIcon.icns
