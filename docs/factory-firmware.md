# How the factory firmware saves power and detects people

The factory firmware ran for weeks on one battery charge. OpenIPC with this repository's drivers that never slept ran for 15 to 18 hours. This page explains the difference from a reverse-engineering pass over the factory RTOS image (`p2pcam.bin`, loaded at `0x40000000`) and the coprocessor's own UART log. It also lists the coprocessor commands; stages 4 to 14 use some of them to run the same power cycle from Linux.

Evidence levels: **observed** (seen on the unit), **from the factory firmware** (read from the RTOS image or the factory UART logs, not exercised by us), **assumption** (inferred, not tested). Function names below are the factory firmware's own: they appear in its log strings and were used to name the functions in a Ghidra analysis. Addresses refer to the factory image as loaded. The image, the analysis database and the decompiled code are private and not in this repository.

## Summary

- **The SoC is switched off most of the time.** The Wi-Fi/battery coprocessor (a Hi3861L, SDK `Hi3861LV100R001C00SPC032`, coprocessor firmware `3.2.23`; from its UART log) stays on. It keeps the Wi-Fi association and can keep a TCP connection to a server. It powers the SoC on for a PIR alarm, a button, a wake-up packet from the server, USB power or a timer. After the event the SoC asks to be switched off again. Without the sleep stages OpenIPC keeps the SoC, the sensor, the ISP and the encoder running all the time.
- **The PIR sensor belongs to the coprocessor.** The SoC switches it on and sets its sensitivity with two commands.
- **Person detection ran on the camera.** HiSilicon's `hi_ivp` library is linked into the image, together with a model file (`/home/res_ivp/res_ivp_zip.bin`). After a PIR wake-up the firmware waits for its result, then either sends an alarm or goes back to sleep at once ("PIR NO HUMAN, SLEEP"). OpenIPC does not include this library.
- **Everything needed for the power cycle can be sent over the link we already drive.** The commands are frames on the same SDIO control channel that the driver uses for the station commands.

## The coprocessor link

The SoC and the coprocessor exchange **messages** inside the SDIO control frames described in [the Wi-Fi coprocessor](wifi-companion.md). Each message starts with an 8-byte header followed by the payload (from `PDT_SYSLINK_SendAsyncCmdMsg` at `0x40133c20`):

| Offset | Size | Meaning |
|---|---|---|
| 0 | 1 | channel: `0x8a` the coprocessor's application, `0x9a` its Wi-Fi part, `0x8b` its firmware upgrade |
| 1 | 1 | command |
| 2 | 1 | 1 for the first fragment |
| 3 | 1 | 1 for the last fragment |
| 4 | 2 | offset of this fragment (little endian) |
| 6 | 2 | 8 + payload length (little endian) |

Messages longer than 450 payload bytes are split into fragments. In the stage 3 driver this header is bytes 32 to 39 of the SDIO frame (`send_station_request` builds `9a <op> 01 01`). The driver also copies the length into byte 28. Byte 20 to 23 of the SDIO frame carry a queue identifier: `0x20a0b003` for `0x9a`, and `0x20a0b002` for `0x8a` (observed).

A synchronous request waits for a reply with the same channel and command + 1 (`PDT_SYSLINK_SendSyncCmdMsg`).

### Commands from the SoC (from the factory firmware)

`0x8a` (application):

| Cmd | Payload | Meaning | Where it is used |
|---|---|---|---|
| `0x51` | none | start a coprocessor firmware upgrade | `PDT_MCU_UPG_Update`; never send |
| `0x61` | 4 bytes, u32 | answer to `0xa0`: 1 = ready to be switched off, 0 = busy | `PDT_SYSLINK_DeinitCamera` |
| `0x63` | 3 bytes | coprocessor log level and dump switch | `HI_PDT_SYSTEM_SetLogLevel` |
| `0x64` | none | request the coprocessor version (answer `0xa1`) | test shell |
| `0x65` | 4 bytes | unknown setting, cached by the SoC | not traced |
| `0x71` | none | reboot the SoC | `HI_MCUCTRL_SOCReboot` |
| `0x72` | none | switch the SoC off | `HI_MCUCTRL_SOCPowerDown` |
| `0x73` | none | reset the coprocessor | `HI_MCUCTRL_MCUReset`, after a factory reset |
| `0x77` | 1 byte | SoC state: 1 during an upgrade, 2 otherwise, **7 just before standby** (assumption from the callers) | `HI_PDT_SYSTEM_Standby`, `HI_HAL_WIFI_STAStandby` |
| `0x78` | 2 bytes, u16 = PIR setting (0 = off; the other values are the cloud setting, probably 1 to 3) | switch the PIR | `hi_los_service_init`, `_setPirSwitch`, `PDT_TEST_MCU_ClosePIR` |
| `0x79` | 2 bytes, u16 = sensitivity << 8 | PIR sensitivity: the app's settings low, middle and high are sent as 1, 3 and 5 (`IPC_APP_set_pir_ctl`); a fourth setting keeps the stored value | `hi_los_service_init`, `_setPirSens` |
| `0x7a` | 6 bytes | set the coprocessor clock | `PDT_TEST_MCU_SetDateTime` |
| `0x7b` | 4 bytes, u32 seconds (0 = off) | wake-up timer | `HI_HAL_WIFI_STAStandby`, `PDT_TEST_MCU_SetWakeUpTimer` |
| `0x7c` | 16 bytes | unknown, no direct caller (probably the "default data" that the coprocessor logs as `longAlive`, `maxAliveTime` and the battery limits; assumption) | |
| `0x7e` | 1 byte | **coprocessor watchdog over the SoC** (`SET_HEARTBEAT` in the coprocessor log) | `0x4014a384` |
| `0x92` | none, sync, 4-byte answer | read the power state | `HI_MCUCTRL_GetCurPowerInfo` |

`0x9a` (Wi-Fi part):

| Cmd | Payload | Meaning |
|---|---|---|
| `0x01` | none | reset addresses |
| `0x03` | none | **system standby**: the SoC is about to be switched off |
| `0x04`, `0x05` | none | stop, start the server keep-alive |
| `0x06` | none | ultra-deep sleep (`HI_MCUCTRL_SystemClose`, everything off) |
| `0x07` | 304 bytes | keep-alive authentication request: on/off, type (0 none, 3 Tuya), length, data |
| `0x08` | 302 bytes | keep-alive authentication data (the answer to the server's challenge; Tuya only) |
| `0x20`, `0x21` | 136 bytes, none | soft AP start, stop |
| `0x22`, `0x23`, `0x24`, `0x26` | | station start, stop, connect, disconnect (`0x22` to `0x24` are used by our driver) |
| `0x28` | none, sync, 4-byte answer | signal strength |
| `0x2a` | 1 byte | scan |
| `0x2c` | 261 bytes | wake-up packet pattern (`HAL_WIFI_SetNetPattern`); see [waking from the network](remote-wake.md) |
| `0x30` | 293 bytes | keep-alive server parameters (`HAL_WIFI_SetKeepAlive`) |

### Messages from the coprocessor (from the factory firmware, dispatch table at `0x40537ee4`)

| Cmd | Meaning | Note |
|---|---|---|
| `0x01` | factory reset requested | |
| `0x02` | low battery alarm | |
| `0x03` | **PIR alarm**; payload byte 0: 1 = start, 0 = end | `PDT_SYSLINK_PirAlarm` |
| `0x04` | Wi-Fi alarm | |
| `0x05`, `0x06` | external power in, out | |
| `0x07` | key event | |
| `0x08`, `0x09` | debug report, get info | |
| `0xa0` | **"deinit camera"**: the coprocessor asks whether it may switch the SoC off; the SoC answers `0x61` | `PDT_SYSLINK_DeinitCamera` |
| `0xa1` | coprocessor version | |
| `0xa2` | PowerInfo (status, usb, capacity) | observed, see [the Wi-Fi coprocessor](wifi-companion.md) |
| `0xa3` | coprocessor upgrade finished | |
| `0xa4` | ring key | |
| `0xa5` | "Wi-Fi key": **the front button on this unit** | observed: the button arrives as `0xa5` |
| `0xa6` | tamper key | |
| `0xb0` | standby notice (the factory handler only logs it) | |

The stage 3 driver logs every `0x8a` message as `doorview_control: command=..`. **Observed:** a PIR alarm arrives as `8a 03 01 01 00 00 09 00 <b>` with `b` = `01` at the start and `00` at the end of a movement, after `8a:78 01 00` (PIR on); `8a:78 00 00` stopped them.

## Why `0x7e` silences the camera

A test sent `8a:7e` with payload `01`. The factory firmware names this command `SET_HEARTBEAT`, and the coprocessor counts heartbeats from the SoC (`losHbCnt` in its log) and prints `mcu check los heatbeat`. **Assumption:** `01` switched on a watchdog that expects regular heartbeats from the SoC. The test module never sent them, so the coprocessor switched the SoC off, and only the power button brought it back. This fits what was observed: a silent UART and a camera that needed the button. In the factory boot log the coprocessor prints `HI_SYSLINK_MSG_S2M_SET_HEARTBEAT [0]!` right after the link comes up; whether `[0]` is the payload is not known. Do not send `0x7e` with a non-zero value.

## The wake-up reason

When the coprocessor powers the SoC on, the first exchange on the two wake-up GPIOs (what `syslink_poll.ko` does) carries the **reason** as a string. The factory boot log shows `send wakup reason:poweron, len:8 to camera`. The frame is a length byte, the string with its NUL, and a check byte (bitwise NOT of the XOR of the bytes before it). That is exactly the `08 "poweron\0" <check>` frame that our driver accepts. The factory firmware knows these strings (`HI_PDT_SYSLINK_GetWakeUpReason` at `0x401347ac`):

| String | Code | Meaning |
|---|---|---|
| `pir` | 0 | PIR alarm |
| `timer` | 1 | wake-up timer (`0x7b`) |
| `key` | 2 | key |
| `poweron` | 3 | power applied, or anything unknown |
| `wifi` | 4 | wake-up packet from the server (the pattern of `0x2c`) |
| `electry` | 5 | probably external power |
| `usb` | 6 | USB |
| `dropline` | 7 | Wi-Fi connection lost |
| `ringkey` | 8 | ring key |
| `wifikey` | 9 | Wi-Fi key (probably the front button, see `0xa5`) |
| `tamperkey` | 10 | tamper key |

Stage 4 accepts every one of these strings. The stage 1 driver accepts only `poweron`. Observed on the unit: `pir`, `timer`, `poweron`, `wifi` and `wifikey` (the front button).

## The factory power cycle (from the factory firmware)

1. **Wake-up.** The coprocessor powers the SoC and sends the reason. The factory U-Boot runs `quickstart` before the RTOS. The RTOS is HiSilicon's LiteOS quick-start design: besides `HI_PDT_QUICKSTART_InitOsDrv` it has `HI_PDT_QUICKSTART_InitMediaDrv`, `SAMPLE_QUICKSTART_InitMedia`, `QuickStart_SetMIPIReg` and `QuickStart_SetISPQuickStart` (in the VI start-up), `gc2053_GetQuickStartFlag` and a snapshot cache (`_cache_snapshot`, `los_get_cached_snapshot`); from the function names. This suggests that the sensor and the ISP are prepared before the application starts, which Linux on this SoC has no counterpart for (assumption). In the factory boot log the SoC asked for the wake-up reason **0.44 s after the coprocessor switched it on** (`poweron soc finished` at 0.794 s, first `FillBootInfo` at 1.236 s of coprocessor time).
2. **Detection** (`los_wakeup_check_record` at `0x400dd818`). For a PIR wake-up the firmware caches a snapshot, starts `hi_ivp` and polls every 100 ms until the detector has finished:
   - **person:** "PIR HUMAN ONLINE RECORD" (cloud alarm and recording) or "OFFLINE RECORD" (SD card);
   - **no person:** "PIR NO HUMAN, SLEEP" and a standby request at once;
   - the `bird` variants mean an alarm without a person when that mode is configured.
3. **Staying awake.** An alive timer (`PDT_STATEMNG_CreateAliveTimer`; `maxAliveTime = 20` in the coprocessor log, default 180 s) and a 5 s check (`PDT_STATEMNG_WakeupCheckStandbyTimeOutTimerProc`) decide when to sleep. `hi_los_is_readby_standby` refuses while a live stream, an upgrade, a reset, a recording, the LCD, playback or a Wi-Fi connection is in progress. After about five minutes of refusals it gives in.
4. **Standby** (`HI_PDT_SYSTEM_Standby` at `0x4014f4fc`, `HI_HAL_WIFI_STAStandby` at `0x40149138`):
   1. optionally `9a:30` (keep-alive server) and `9a:2c` (wake-up pattern), then `9a:05` and the server authentication: this is what allows a wake-up from the cloud;
   2. `8a:7b` with the next timer wake-up, if any;
   3. **`8a:77 07`**;
   4. **`9a:03`**;
   5. the coprocessor asks with `0xa0`, and the SoC answers **`8a:61 01 00 00 00`** when it is ready (order inferred from the handlers);
   6. the SoC waits about 5 (assumed seconds) and reboots itself if it is still powered ("standby timeout, soc reboot now").

**The coprocessor's own guard (observed in its UART log under OpenIPC):** about 70 s after its start it printed `mcu check soc alive: 1, syslink established:0, system reboot` and restarted the system, because the SoC had not brought up the link in time. Our drivers bring the link up well before that; the coprocessor UART has not been watched since, so this is not confirmed.

## Waking the camera from the network (from the factory firmware)

The factory firmware can be woken by its cloud while the SoC is off. Before standby, `HI_HAL_WIFI_STAStandby` (`0x40149138`) sends the authentication request (`9a:07`, through `HI_PDT_SYSTEM_SetKeepaliveAuth`), the wake-up pattern (`9a:2c`, `HAL_WIFI_SetNetPattern` at `0x40148c74`, taken from the Tuya SDK's "wakeup data"), the servers (`9a:30`, `HAL_WIFI_SetKeepAlive` at `0x40148e40`: the Tuya low-power server on port 443, an interval of 60 s, the SDK's keep-alive packet) and starts the keep-alive (`9a:05`); for the Tuya type it then answers the server's challenge (`9a:08`, `HI_PDT_SYSTEM_DoSvrKeepaliveAuth`). The firmware also handles the types "none", "ycc" and "tange", and its test shell has `wifi start keepalive`, which sends only `9a:2c` (empty), `9a:30` (a test server `192.168.3.104:5321`, 30 s, no packet) and `9a:05`.

**Observed:** without authentication, with a server of our own, the coprocessor keeps the connection while the SoC is off and wakes it with the reason `wifi` on a 6-byte pattern. The payloads, the coprocessor's view from its log and the measurements are in [waking from the network](remote-wake.md). One correction to the layout read from this firmware: the coprocessor takes the pattern from the fourth of the four entries in `9a:2c`, which the factory firmware fills with the same pattern as the other three.

## Battery scale (from the coprocessor log)

The coprocessor logs `capacity:<raw> min:458 lwo:475 percent:<n>` and, when the link comes up, `bCfg1 = 458`, `bCfg2 = 475`, `bCfg3 = 558`. The logged pairs fit `percent = (raw − 458) × 100 / (558 − 458)`, capped at 99 while charging (raw 521 → 63; raw 565 → 99). **Assumption:** the raw value follows the battery voltage (558 near full, 475 the low warning, 458 empty). This explains the 13 % reading under load and the 88 % reading on the charger.

## Where the cloud sits

The application calls the Tuya IPC SDK, which brings its own MQTT client, libuv, mbedTLS, P2P streaming and cloud storage. The calls from the product code are few and named: `tuya_ipc_init_sdk`, `tuya_ipc_start_sdk`, `tuyaHumanDetect`, `tuyaPirDetect`, `tuya_ipc_notify_with_event`, `tuya_ipc_notify_door_bell_press_generic`, and the standby gate `is_tuya_can_standby`. When the cloud does not answer, the firmware logs "SendOnlineNotice failed … standby now" and also has an offline path (`PIR … OFFLINE RECORD`). The power cycle itself (steps 1 to 4) has no cloud call apart from the optional keep-alive server.

## What the stages use

`syslink_poll` accepts every wake-up reason; the network driver sends the `8a` messages for the PIR, its sensitivity, the timer and the standby; the daemon decides when to sleep; person detection runs on a server from the snapshot. The wake-up from the network uses a keep-alive server of our own ([waking from the network](remote-wake.md)).

The alternative, the factory image without its cloud, would keep the quick start and `hi_ivp`. It was not followed: the factory flash has never been restored, the patch would be binary surgery on a 7 MB image without symbols, and every test would be a full flash write.

## Not established

- The detection range at each sensitivity level and the cool-down between alarms. On the unit level 1 reacted only to a hand about 5 cm from the lens, level 3 to a person about 1 m away during a wake-up but not while awake, and level 5 to every walk into the picture while awake. The factory firmware never sends 2 and 4.
- The payloads of `0x65` and `0x7c`; the "wake line threshold" (one server, threshold 1, was observed).
- How long the coprocessor waits for the `0x61` answer. After a standby without a keep-alive and a wake-up by the power button the coprocessor had to join the access point again, and MQTT was back 33 s after the U-Boot banner; with a keep-alive it stays associated.
- The time from power-on to the first picture of the factory firmware (the 0.44 s above is the wake-up reason, not a picture).
- Whether the factory power-cycle order is the same on other coprocessor firmware versions (one unit, `3.2.23`).
