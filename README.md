# Balance

**Use your Wii Balance Board as a bathroom scale on recent versions of macOS.**

Step on the board and your weight is recorded. Balance shows how it changes over time and your left/right balance, and can send every measurement to Garmin Connect.

![The Balance window in demo mode, with made-up data](docs/screenshot.png)

## Why another one?

Balance is an alternative to the existing Wii Balance Board software for the Mac. It is inspired by it, and was written to solve its incompatibilities with recent macOS versions.

- [WiiScale](https://github.com/damariei/wiiscale) was made for Mac OS X 10.6 and later. In 2023 a user reported that the board [no longer connects on macOS Ventura](https://github.com/damariei/wiiscale/issues/8).
- During pairing, the board expects a PIN made of raw bytes, which the public macOS Bluetooth API garbles. Balance sends it intact, using the method found by Dolphin's [WiimotePair](https://github.com/dolphin-emu/WiimotePair).
- Balance then reads the board through the standard macOS game controller interface (IOKit HID). No driver, no extra Bluetooth adapter.

**Compatibility:** tested with a real board on macOS 27 (Apple Silicon). The app targets macOS 14 and later, but other versions and Intel Macs have not been tested. Reports are welcome in the issues.

## Install

1. Download **Balance-1.0.zip** from the [latest release](https://github.com/jeremy75006/wii-balance-mac/releases/latest) and open it.
2. Move **Balance** to your Applications folder and open it. macOS blocks it the first time, because the app is not notarized by Apple.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.
4. Allow Bluetooth access when asked.
5. Click **Appairer la planche** ("Pair the board"), then press the red SYNC button under the board's battery cover. After that, the board's front button is enough.

The app's interface and the code comments are currently in French.

### Build it yourself

You need Apple's command line tools (`xcode-select --install`). Xcode is not required.

    git clone https://github.com/jeremy75006/wii-balance-mac.git
    cd wii-balance-mac
    ./construire.sh && open Balance.app

`construire.sh` ("build") runs the tests, then builds the app.

## Features

- Automatic weighing: the weight is saved once you stand still, and the zero is set automatically.
- Uses the factory calibration stored in the board, with temperature correction.
- History with a 7-day trend, over 1 month, 3 months, 1 year or everything.
- Asks for confirmation when a weight is far from the previous one.
- Turns the board off after 3 minutes without use, to save its batteries.
- Measurements stay on your Mac, in a CSV file: `~/Library/Application Support/Balance/mesures.csv`.
- Try it without a board, using separate made-up data: `./Balance.app/Contents/MacOS/Balance --demo`

This is not a medical device.

## Garmin Connect (optional)

Click **Connecter Garmin…** and sign in on Garmin's own page. New measurements are then sent automatically.

- Balance puts a FIT file into Garmin Connect's import page, inside its own web view. It does not read or store your email or password. The session lives in the app's cookies, which **Déconnecter** ("Disconnect") clears.
- A measurement is marked as sent only once Garmin confirms it. Otherwise it stays on your Mac and is sent later.
- Deleting a measurement in Balance does not delete it from Garmin.
- This is not an official Garmin integration. It may stop working if the page changes. Check that Garmin's terms allow this use for you.

## Code

| File | Role |
| --- | --- |
| `src/Core.swift` | Calculations, weighing, CSV file |
| `src/Board.swift` | Reading the board (IOKit HID) |
| `src/Pairing.m` | SYNC pairing, through private macOS methods that an update could change |
| `src/Fit.swift` | FIT file and record of what was sent |
| `src/Garmin.swift` | Sending to Garmin Connect |
| `src/App.swift` | Window |

`./tests/envoi.sh` tests the Garmin upload against a fake local server (needs `python3`).

## Credits

- [WiimotePair](https://github.com/dolphin-emu/WiimotePair), by the Dolphin Emulator Project: the pairing method that works on recent macOS versions.
- [wiimosc](https://github.com/MartinBloedorn/wiimosc), by Martin Bloedorn: a useful reference for using that method.
- [WiiScale](https://github.com/damariei/wiiscale): the original idea of a Balance Board scale for the Mac.
- [WiiBrew](https://wiibrew.org/wiki/Wii_Balance_Board): documentation of the board's protocol.

Written with the help of Claude Code.

## License

Free and open source software, under the [GNU GPL, version 2](LICENSE) or any later version.

Not affiliated with Nintendo, Garmin or Apple. Wii and Wii Balance Board are trademarks of Nintendo.
