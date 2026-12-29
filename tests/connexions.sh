#!/bin/zsh
# Essaie les connexions par clé et par autorisation contre de faux services locaux (python3 requis).
cd "${0:A:h}/.."
T=$(mktemp -d); trap 'kill $SP 2>/dev/null; rm -rf "$T"' EXIT
swiftc -O -parse-as-library src/Core.swift src/Fit.swift src/Services.swift src/Link.swift src/Garmin.swift src/Cloud.swift tests/connexions.swift -o $T/essai || exit 1
python3 tests/faux_services.py 8792 & SP=$!
sleep 1; $T/essai http://127.0.0.1:8792
