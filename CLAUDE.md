# Garmin Connect IQ Watchface — Project Notes

Analog watchface for **fēnix 8 Solar 47mm** (MIP display). Targeting publication on Connect IQ Store. Single device for now.

## Tech

- **Language**: Monkey C.
- **SDK**: `~/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.1.0-2026-03-09-6a872a80b/`
- **Min API**: 5.0.0 (declared); device runs CIQ 6.0+.
- **Display**: MIP, 260×260 round, 8 bpp with restricted RGB 2-2-2 palette (4 levels per channel: `0x00 / 0x55 / 0xAA / 0xFF` → 64 hardware colors). Custom RGB values get clamped — pick palette-aligned hex.

## Build

```bash
SDK="$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.1.0-2026-03-09-6a872a80b"
"$SDK/bin/monkeyc" -d fenix8solar47mm -f monkey.jungle -o bin/AnalogMIP.prg -y ~/.Garmin/ConnectIQ/developer_key.der -w
```

`-w` enables warnings. Output: `bin/AnalogMIP.prg`.

## Run in simulator

```bash
# Launch simulator if not running
open "$SDK/bin/ConnectIQ.app"

# Side-load PRG (kills any prior monkeydo first)
pkill -f "monkeydo bin/AnalogMIP" 2>/dev/null
"$SDK/bin/monkeydo" bin/AnalogMIP.prg fenix8solar47mm &
```

In simulator menus:
- **Settings → Position → GPS Position**: needed for sunrise/sunset (`Weather.getSunrise/Sunset` returns null without a fix).
- **Settings → Time → Tick** to advance the clock manually.
- **File → Edit Persistent Storage**: edit `Application.Properties` directly to test settings without using the on-device menu.

## Deploy to device

Fenix 8 Solar mounts as **MTP / File Transfer** by default on macOS, NOT Mass Storage — `cp` won't work.

Options:
1. On the watch: **Settings → System → USB Mode → Mass Storage** (if available), reconnect, then `cp bin/AnalogMIP.prg "/Volumes/GARMIN/GARMIN/APPS/"`.
2. Open **Android File Transfer**, drag `bin/AnalogMIP.prg` into `Internal Storage/GARMIN/APPS/`.

After copy: from active watchface, hold MENU → Watch Face → select.

## Architecture

Single-buffer rendering pattern:

- `onLayout` allocates a 260×260 `BufferedBitmap` (~67 KB out of 128 KB watchface budget) and pre-loads vector fonts and bitmap resources.
- `onUpdate` (called once per minute by the system) re-renders the entire static face — chapter ring, ticks, complications, hour & minute hands, alt-timezone rim marker — into the buffer, then blits to the screen and overlays the second hand.
- `onPartialUpdate` (called every second; runs under a tight watchdog ~30 ms) sets a clip rect around the second hand's old + new positions, blits the buffer in that clip, redraws second hand and pivot. Nothing else happens here. **Anything heavy in this path will trip the watchdog.** If it exceeds the power budget, the system stops calling it, and `AnalogDelegate` tells the view to leave out the second hand while asleep.

`renderFace` order: black background → chapter ring (minute and hour ticks + digits) → steps arc + label → weekdays → weather → round HR/UV-index indicators → sunrise/sunset arc → Body Battery arc → pressure → wind → digital time → hour/minute hands → alt-timezone rim marker. Pivot is drawn last on top in `onUpdate` (outside the buffer).

## Quirks worth remembering

- **VectorFont**: `Graphics.getVectorFontNames` is not available on this device (compile error — undefined symbol). Each `getVectorFont` call must be wrapped in `try/catch` because the device throws on unknown face/size combos. Empirically, `RobotoCondensedRegular` at size 22 works for the weekday letters; the device has no LCD-style font, so the digital time is drawn as seven-segment digits (`drawSegmentDigit`). Other faces/sizes either return null or throw — search for them via `loadVectorFontOrNull` if needed. There is no public API to list installed fonts.
- **Custom TTF as VectorFont resource is not supported** by the SDK 9.1.0 resource compiler — `<font filename="*.ttf">` parses the file as Garmin's bitmap `.fnt` format and fails. Vector fonts must be loaded via `Graphics.getVectorFont` from the device's pre-installed font set.
- **Per-pixel drawing is expensive**: `drawPoint` over a large area trips the watchdog even in `onUpdate`. The date block stipple (`fillDateBlockStipple`) is small enough to be fine.
- **Sun times are cached per hour + timezone**: `updateSunTimes` feeds the left-hand 24h arc (`drawSunIndicator`). Location comes from `Weather.getCurrentConditions().observationLocationPosition`, falling back to `Activity.getActivityInfo().currentLocation`. Both are always null without the `Positioning` permission. Without a location the arc is plain grey.
- **Fonts are cached in `onLayout`**: don't add `getVectorFont` calls to the per-minute hot path.
- **Sensor sample reads are sparse**: `getHeartRate / getStressLevel / getBodyBatteryLevel` use `firstValidSample` which scans up to 10 history samples to skip null values between measurements.
- **`getVectorFontNames` is not callable** on this device (referencing it fails to compile); enumerate by trying known face names instead.
- **`Complications` permission is `ComplicationSubscriber`** (the literal string `"Complications"` is rejected by the manifest validator).

- **Wind arrow**: relative to the compass (`Activity.Info.currentHeading`) only while awake, when `onUpdate` runs every second; the buffer re-renders when the heading moves by `HEADING_STEP`. Asleep it is grey and north-up.
- **QNH**: the simulator returns random `SEA_LEVEL_PRESSURE` values; anything outside 870-1090 hPa is shown as `----`.
- **Simulator can wedge** on the loading triangle after many reloads; restart it before suspecting the code.

## Code conventions

- Comments and identifiers in **English**.
- Comments are sparse — only for non-obvious WHY (palette quirks, watchdog constraints, hardware caps).
- New constants go in the constant block at the top of `AnalogView.mc` near related ones.
- Magic numbers for one-off cosmetic offsets are tolerated for now; promote to constants if reused.

## Settings

- On-device: `AnalogApp.getSettingsView()` returns a `Menu2` (`Settings.mc`). Becomes available in the watch menu only after the watchface is **applied** (not visible from the install/preview screen). Also requires `resources/settings/settings.xml` to be present.
- Mobile: `resources/settings/settings.xml` declares the same properties for Garmin Connect Mobile.
- Properties are declared in `resources/settings/properties.xml` (`altHandEnabled`, `altHandOffsetMin` in minutes). Defaults: enabled, UTC+3 (Moscow). Values stored on the device override changed defaults, so rename the key when a new default must take effect.

## Resources layout

```
resources/
  drawables/        launcher_icon.png, steps_icon.png, drawables.xml
  settings/         properties.xml, settings.xml
  strings/          strings.xml (AppName + setting labels)
```

## Known limitations / not implemented

- Training Readiness is not exposed by the public CIQ API. Available via Complications: `RECOVERY_TIME` (number of hours), `TRAINING_STATUS` (categorical string). Neither is used now. The `ComplicationSubscriber` permission is kept for `SEA_LEVEL_PRESSURE`, the QNH fallback.
- Next-alarm time and active timer are not exposed by the public API. Only `DeviceSettings.alarmCount` is.
- Alt-timezone list is hard-coded in `Settings.mc` (`OFFSETS` array, in minutes). The user's configured world-clock zones are not accessible from a watchface.
