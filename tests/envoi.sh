#!/bin/zsh
# Essaie l'envoi vers Garmin contre un faux serveur local (python3 requis).
cd "${0:A:h}/.."
T=$(mktemp -d); trap 'kill $SP 2>/dev/null; rm -rf "$T"' EXIT
swiftc -O -parse-as-library src/Core.swift src/Fit.swift src/Services.swift src/Link.swift src/Garmin.swift tests/envoi.swift -o $T/envoi || exit 1
python3 tests/faux_garmin.py 8791 & SP=$!
sleep 1; $T/envoi http://127.0.0.1:8791
