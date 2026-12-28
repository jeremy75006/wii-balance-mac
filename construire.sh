#!/bin/zsh
# Teste les calculs puis construit Balance.app dans ce dossier.
set -e
cd "${0:A:h}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -O src/Core.swift src/Fit.swift tests/main.swift -o $T/tests & A=$!
clang -c -O2 -fobjc-arc src/Pairing.m -o $T/Pairing.o
APP=$T/Balance.app; mkdir -p $APP/Contents/MacOS
swiftc -O -parse-as-library -import-objc-header src/Pairing.h src/Core.swift src/Fit.swift src/Board.swift src/Garmin.swift src/App.swift $T/Pairing.o \
  -framework IOBluetooth -framework IOKit -o $APP/Contents/MacOS/Balance
wait $A; $T/tests
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Balance</string>
<key>CFBundleExecutable</key><string>Balance</string>
<key>CFBundleIdentifier</key><string>local.balance</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleDevelopmentRegion</key><string>fr</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Balance se connecte à la Wii Balance Board pour lire ton poids.</string>
</dict></plist>
P
codesign --force --sign - $APP
rm -rf Balance.app; mv $APP Balance.app
echo "Balance.app est prête."
