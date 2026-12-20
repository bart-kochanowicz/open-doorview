# Night vision: IR-cut filter and IR LEDs

The camera has an IR-cut filter and IR LEDs, and both are switched by **one GPIO**. Majestic already contains the day/night logic; it only needs to be told the pin.

## Where the pin comes from

- The factory firmware keeps a small hardware table in `hardinfo.bin` (JFFS2 partition `0x5e0000`). Its `<GPIO>` block lists `IrCut1B` as `10_0x00000000_0_1`, next to `LcdEn` (`15_…_0_1`), `BlueLed` (`16_…_0_1`) and `SpeakerCtrl` (`17_…_0_0`). The notation is decimal bank and pin: `15` is GPIO1_5, which is Linux GPIO 13 (already used for the LCD backlight), so `10` is GPIO1_0, **Linux GPIO 8**. *Read from the factory firmware.*
- The factory board setup (`p2pcam.bin`, function at file offset `0x13b260`) writes pin-mux values for GPIO1_1, GPIO1_4, GPIO1_6 and GPIO1_7 and **does not touch GPIO1_0**, so the pad keeps its OpenIPC default (`0x120c0000` reads `0x1000`) and no pin-mux change is needed. *Read from the factory firmware; the OpenIPC value was observed on the unit.*

## What was observed on the unit

- Driving GPIO 8 high by hand (sysfs, RAM only) made the picture magenta, the typical sign of a retracted IR-cut filter, and the IR LEDs lit (seen through a phone camera). Low gave normal colours and the LEDs were off. So **high is night, low is day**, which is Majestic's default polarity for a single pin (no `irCutSingleInvert` needed).
- With `nightMode.irCutPin1: 8` in `/etc/majestic.yaml`, Majestic takes the pin (`set_gpio(8, 0)` by day). `GET /night/on` gave `Change mode to NIGHT`, the pin went high and the picture turned black and white and readable, with the night IQ profile loaded; `/night/off` went back.
- Majestic only switches by itself with `nightMode.lightMonitor: true` (the default is false: it then switches only while someone watches). With it on, covering the lens made it switch to night within about 15 s without any viewer.

## Configuration

```yaml
isp:
  slowShutter: medium
nightMode:
  autoNightGain: 16
  autoDayGain: 4
  autoNightDelay: 1
  monitorDelay: 1
  irCutPin1: 8
  lightMonitor: true
```

Write it to `/etc/majestic.yaml` (a flash write: two identical overlay reads first) and restart Majestic. Defaults that matter: `irCut` and `backlight` are `auto`, `switchBy` is `picture`, 15 s of darkness before night and 60 s of brightness before day. `slowShutter: medium` is explained under the noise profile below; the install guide's lighter video profile uses `disabled`, which keeps 5 fps for video.

## Noise profile for the GC2053

Majestic runs `/etc/sensors/iq/default.ini`, a link to `imx307.ini`, on this GC2053 camera, because it uses "the profile named after the sensor, or `default.ini` when there is none" and there is no `gc2053.ini`. The factory firmware's `Day_level0.xml` (partition `fs-c`; `sensor.cfg` and `hwcfg.ini` say `gc2053`) has an `NR` page with `Auto.FineStr`, `Auto.CoringWeight` and `Auto.CoarseStr`, 16 values per ISO step: the same fields as `FineStr`, `CoringWgt` and `CoarseStr_0..3` in Majestic's profile. The factory values are much stronger at high gain (`CoringWeight` 60 against 0, `FineStr` about 80 against 40 to 50). `tools/gc2053-iq.sed` replaces those twelve lines, in `[static_nr]` and in `[ir_static_nr]` (the section used at night); it is written for the `imx307.ini` whose SHA-256 is in its header. The result, `/etc/sensors/iq/gc2053.ini` (143,745 bytes, about 21 KB compressed in the JFFS2 overlay), is picked up by name; **deleting the file undoes it**. Majestic's log then says `IQ /etc/sensors/iq/gc2053.ini: …`.

Measured on the unit (observed), nobody moving in a nearly dark room, night mode forced, runs back to back:

| | motion rectangles per 10 s | picture at `qfactor=45` | sensor gain |
|---|---|---|---|
| `imx307` profile (before) | 636 | 276 KB | 22,528 |
| `gc2053` profile | 211, then 185 | 234, then 229 KB | 27,036 |
| `gc2053` and `slowShutter: medium` | 64 | 197 KB | 22,528 |
| `gc2053` and `slowShutter: high` | 152, then 94, 43, 29 (per 8 s) | 205 KB | 22,528 |

- `slowShutter` lengthens the exposure in the dark (40 ms to about 53 ms here) at a lower frame rate; `high` gave no longer exposure than `medium`, and the spread of the counts is large, so `medium` was kept. It costs video frame rate, which is irrelevant while the main stream is 1080p.
- A hand waved in front of the lens for 12 s with the final settings gave about 37 rectangles per second against about 13 per second without it: roughly **3 times the noise** (1.6 times before the profile).
- Daylight: a picture taken afterwards in a lit room has natural colours and good detail, no visible softening compared with the older daylight pictures (a visual comparison, at a different `qfactor`).

The PIR is the motion source since stage 7, so this noise no longer matters for motion. If you use Majestic's video motion detector instead, see [motion in the dark](#video-motion-detection-in-the-dark).

## Night mode right after a wake-up

Since the camera sleeps between events, every wake-up starts Majestic in day mode. With the defaults it went to night only when the exposure ran out completely (`autoNightGain` empty), and only after 15 s of darkness; the picture after a PIR wake-up is taken about 1 s after Majestic answers and the camera sleeps again 60 s later. **Observed on the unit:** in the dark the exposure sat at its maximum (485 ms) with a gain of 53x to 75x for 48 s, the IR pin stayed low, and the picture of the wake-up was dark and in colour.

`autoNightGain: 16` (night at 16x gain), `autoDayGain: 4` (day again at 4x or less), `autoNightDelay: 1` and `monitorDelay: 1` (seconds) make Majestic decide from the gain within its first second. **Observed on the unit:** after a Majestic restart in the dark the IR pin went high 3.1 s after the start and stayed high (27 s watched), and the picture was black and white and readable. The first picture of a wake-up still came before the switch (Majestic answers before it has measured the light); stage 13 makes the daemon wait for night mode (`night_wait_ms`, see the [install guide, step 18](install-guide.md#step-18-optional-stage-13-the-night-picture-after-a-wake-up)). The day threshold of 4x is a guess: the gain in daylight was not measured, and the gain with the IR LEDs lit is lower than without them (Majestic checks day with the lamp down, `night_probe_*` in `/metrics`).

## Video motion detection in the dark

Only for a setup with `motion_video=1`; the stages after 7 use the PIR.

- In a nearly dark room Majestic's motion detector reports rectangles all the time with nobody moving: about 85 per second at sensitivity 3 (the default), 59 at 1 and 38 at 0. A waving hand gave only about 1.6 times the noise, so the sensitivity does not separate movement from noise.
- With the noise profile and `slowShutter: medium` movement is about 3 times the noise, and the daemon's rate threshold (`motion_min_rate=20`, `motion_window=3`) separates the two in night mode with the IR LEDs on.
- In day mode in the same dark room the noise stays above that threshold. The night settings above avoid this case.
- Not tried: `nightMode.switchBy` by the clock or the sun, and a region of interest (`motionDetect.roi`).

## Still open

- **The day threshold** (`autoDayGain: 4`) is a guess: the gain in daylight was not measured.
- **The night picture after a real wake-up** was seen once: IR-lit, but still in colour with a violet cast, because Majestic switches the IR-cut filter and the LEDs before the picture settings; waiting for `picture_night` as well (in `/metrics/night`) would give the grey picture at the cost of a little more time.
- **The IR LEDs** stay on while the camera is awake at night; their power draw was not measured, and with the sleep the camera is awake only for short windows.
