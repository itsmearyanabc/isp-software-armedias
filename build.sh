#!/bin/bash
# Build the Apps Script pages from src/ (edit src/*.html, never the built root files).
set -e
cd "$(dirname "$0")"
osascript -l JavaScript tools/compile.js "$PWD/tools/babel.min.js" \
  "$PWD/src/index.html" "$PWD/index.html" \
  "$PWD/src/master.html" "$PWD/master.html"
# Also publish compiled client app directly to domain-hosting/app/index.html (no iframe, enables Google OAuth + sub-100ms loads)
python3 -c "
txt = open('index.html', 'r', encoding='utf-8').read()
hook = '<script>window.__START_MODE = /[?&]signup\\\\b/.test(location.search) ? \"signup\" : \"login\";</script>\n</head>'
txt = txt.replace('</head>', hook, 1)
open('domain-hosting/app/index.html', 'w', encoding='utf-8').write(txt)
print('Published domain-hosting/app/index.html (', len(txt), 'bytes)')
"
