#!/bin/zsh
# Teste les calculs puis construit Balance.app dans ce dossier.
set -e
cd "${0:A:h}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -O src/Core.swift src/Fit.swift src/Services.swift tests/main.swift -o $T/tests &
APP=$T/Balance.app; mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp icone/Balance.icns $APP/Contents/Resources/
# ARCHS="arm64 x86_64" ./construire.sh : app pour tous les Mac, à distribuer.
A=(${=ARCHS:-$(uname -m)})
for a in $A; do
  ( clang -c -O2 -fobjc-arc -target $a-apple-macos14.0 src/Pairing.m -o $T/Pairing-$a.o
    swiftc -O -parse-as-library -target $a-apple-macos14.0 -module-name Balance -import-objc-header src/Pairing.h \
      src/Core.swift src/Fit.swift src/Services.swift src/Link.swift src/Board.swift src/Garmin.swift src/Cloud.swift \
      src/Digits.swift src/Shutter.swift src/ServicesView.swift src/App.swift $T/Pairing-$a.o \
      -framework IOBluetooth -framework IOKit -o $T/Balance-$a ) &
done
wait
lipo -create $T/Balance-${^A} -output $APP/Contents/MacOS/Balance
$T/tests
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Balance</string>
<key>CFBundleExecutable</key><string>Balance</string>
<key>CFBundleIdentifier</key><string>local.balance</string>
<key>CFBundleIconFile</key><string>Balance</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3.1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Balance connects to the Wii Balance Board to read your weight.</string>
</dict></plist>
P
codesign --force --sign - $APP
rm -rf Balance.app; mv $APP Balance.app
echo "Balance.app est prête."
