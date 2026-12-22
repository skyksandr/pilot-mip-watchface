# PilotMIP

An analog watch face with a pilot's eye for data, built for the **Garmin fēnix 8 Solar 47mm** and its 64-color MIP display. Written in Monkey C for Connect IQ.

<p align="center">
  <img src="docs/day.png" width="340" alt="Watch face in daytime: analog hands, daylight arc, Body Battery arc, pressure and wind">
  &nbsp;&nbsp;
  <img src="docs/night.png" width="340" alt="Watch face at night: the night part of the daylight arc is stretched, Body Battery is low">
</p>
<p align="center"><sub>Simulator screenshots with sample data: day and night.</sub></p>

## What's on the dial

| Where | What it shows |
|---|---|
| **Left arc** | The day from midnight to midnight: night in blue, daylight in yellow, a white marker for now. The current zone is stretched to 70% of the arc. |
| **Upper left** | Time of the next sunrise or sunset |
| **Center top** | Steps against your goal, and a seven-segment digital clock |
| **Upper right** | Weather and temperature |
| **Right arc** | Body Battery, red when drained to yellow when fresh |
| **Left circle** | Heart rate, with stress as the ring |
| **Right circle** | UV index, ring colored by WHO exposure category |
| **Center bottom** | Sea-level pressure (hPa) with its 3-hour trend, then wind direction and speed in knots |
| **Rim** | Orange triangle: a second time zone, Moscow (UTC+3) by default |
| **Bottom** | Day of the week and date |

The **wind arrow** shows where the wind is blowing. While the screen is awake it is blue and turns with the watch, using the compass. Asleep it is grey and north-up.

> [!WARNING]
> Weather comes from Garmin's forecast service, not from a METAR. Do not use this watch face for flight decisions.

## Install

1. Download `PilotMIP.prg` from the [latest release](https://github.com/skyksandr/pilot-mip-watchface/releases/latest).
2. Connect the watch over USB and copy the file to `GARMIN/APPS`. On macOS the watch appears as an MTP device, so you need an MTP client.
3. Unplug the watch, hold MENU on the current watch face, open **Watch Face** and choose **PilotMIP**.

It asks for your location (sunrise and sunset) and sensor history (heart rate, stress, Body Battery, pressure).

## Build from source

You need the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) with the fēnix 8 Solar 47mm device files, and a [developer key](https://developer.garmin.com/connect-iq/connect-iq-basics/getting-started/).

```bash
SDK="/path/to/connectiq-sdk"
"$SDK/bin/monkeyc" -d fenix8solar47mm -f monkey.jungle -o bin/PilotMIP.prg -y /path/to/developer_key.der -w
```

To try it without a watch, start the simulator and run:

```bash
"$SDK/bin/monkeydo" bin/PilotMIP.prg fenix8solar47mm
```

## Settings

The second time zone can be switched off or set to another UTC offset, from the watch face settings on the watch.

## Good to know

- Only the fēnix 8 Solar 47mm is supported. The layout is drawn for its 260×260 screen.
- Sunrise and sunset need a location from Garmin weather or a recent activity. Until there is one, the left arc stays grey.
- Values the watch does not provide are shown as dashes or left out.
- Garmin does not give third-party watch faces alarm times, timers or Training Readiness.

Implementation notes on rendering, the palette and device quirks are in [CLAUDE.md](CLAUDE.md).

## License

[MIT](LICENSE)

---

<sub>Not affiliated with or endorsed by Garmin. Garmin, fēnix, Connect IQ and Body Battery are trademarks of Garmin Ltd. or its subsidiaries.</sub>
