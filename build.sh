#!/bin/bash
# Build the Apps Script pages from src/ (edit src/*.html, never the built root files).
set -e
cd "$(dirname "$0")"
osascript -l JavaScript tools/compile.js "$PWD/tools/babel.min.js" \
  "$PWD/src/index.html" "$PWD/index.html" \
  "$PWD/src/master.html" "$PWD/master.html"
# Publish compiled client app directly to domain-hosting/app/index.html (no iframe, no GAS template tags)
python3 -c "
txt = open('index.html', 'r', encoding='utf-8').read()
txt = txt.replace('<?!= appUrlJson ?>', '(window.ARMEDIAS_APP_URL || \"\")')
txt = txt.replace('<?!= startModeJson ?>', '(/[?&]signup\\\\b/.test(location.search) ? \"signup\" : \"login\")')
open('domain-hosting/app/index.html', 'w', encoding='utf-8').write(txt)
print('Published domain-hosting/app/index.html (', len(txt), 'bytes)')
"
