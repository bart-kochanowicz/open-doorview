# Known limits and open questions

Read this before trusting any part of the project. It says what is true now; the dated observations behind it, with every measurement, are in the [work log](log.md).

## Scope of the evidence

- **One camera.** Everything was developed and tested on a single RH-PD10. Another unit, batch or firmware revision may differ (the board, the MCU firmware, the flash layout).
- **Days, not months.** The interrupt-driven driver ran 8 hours without a stall once, but the overnight run of 2026-11-22 showed **three data-path stalls in 11.5 hours** (see [the stalls](wifi-companion.md#the-data-path-stalls-of-2026-11-22)), and another one happened on 2026-11-23. The daemon's `wifi_reboot` restarts the camera after a stall; the cause of the stalls is unknown. Rare failures cannot be excluded.
- **What ran on the camera.** Every binary in a `payload/` directory ran on the unit, and the installers of stages 3 to 19 were run there. The stage 1 installer has only run on fixture trees (the unit got its stage 1 files from earlier scripts), and the stage 2 installer was hardened after review and has only run on fixture trees too.
- **No restore of the factory firmware has ever been tested.** Two identical reads prove consistency, not that writing them back works.

## Things that are guesses

- **The battery capacity scale.** The percentage follows the battery voltage (the coprocessor log suggests raw 458 empty, 475 low, 558 full; see [the factory firmware](factory-firmware.md#battery-scale-from-the-coprocessor-log)). A reading under load (the screen on) or on the charger is not the charge state, and after a boot the External power entity can be wrong for a few minutes.
- The meaning of power status 2 (charging versus full).
- The panel controller and FPC pinout.
- That the Hi3861 identification of the coprocessor is exact.
- **The early-boot resets after a software reboot.** The first boot after `reboot` resets itself about 3 s after "Starting mdev..."; the second stops in U-Boot's failsafe mode (boot limit exceeded) until the coprocessor resets the SoC about 70 s later; the third succeeds, so a software reboot costs about 85 s. A start by the coprocessor (a wake-up) does not have them. The cause of the first reset is unknown; a hardware watchdog left armed by the previous run is a hypothesis.
- **Unexplained `poweron` wake-ups.** On 2026-11-24, during the network wake-up tests, the camera started twice with the reason `poweron` without anyone touching it (once while awake, once at the moment its RTC timer was due). In one network wake-up the coprocessor logged `syslink beatheart error, reboot camera now!` 10 s after the link came up and restarted the SoC with `poweron`; whether the other two were the same is not known. A deliberately stopped heartbeat gave the same restart, with the reason `poweron` each time.
- **The PIR range.** The factory app sends the sensitivity as 1, 3 or 5; on the unit level 1 needed a hand about 5 cm from the lens, level 3 saw a person about 1 m away, level 5 (installed) reacted to every walk into the picture. The range at level 5, the field of view, the cool-down between alarms and the false alarms are not measured.
- **The day threshold of the night mode** (`autoDayGain: 4`): the gain in daylight at the door was not measured, so the camera could stay in night mode on a dull day. In daylight the wake-up picture may wait up to about 1 s until Majestic has measured the light (not measured).

## Limits of what works

- **[Experimental kernel](building.md#experimental-kernel).** Written by hand to the kernel partition; no stage installs it. **In one of its first ten starts the Wi-Fi did not come up**: the coprocessor never opened port 0, and the camera stayed awake without a network until the heartbeat was stopped by hand. The 19 complete starts of the stock kernel in the saved UART logs had no such failure, which is too few to say whether the kernel is the cause.
- **Recovery from a failed Wi-Fi handshake (stage 19)** gives up after about 3 s and lets the coprocessor restart the camera. [18 later wake-ups](log.md#recovery-from-a-failed-wi-fi-handshake-2026-12-20) had no such failure, so it has not yet met a real one. The picture and the motion report of a failed wake-up are lost. With a permanent fault the camera restarts about every five minutes, never sleeps and empties the battery.
- **Stage 18 is installed on one unit.** A [network wake](log.md#stage-18-installation-2026-12-20) exercised the normal video path and the camera went back to sleep. One button wake showed the picture without green about 6.6 s after the U-Boot banner, then Majestic took over. One PIR wake against a bright window took its picture at about 6.1 s with the LCD dark. A PIR wake in the dark with a face close to the camera remains unverified. These times are with the stock kernel; with the experimental one the button picture came at about 5.9 s and the PIR picture at about 5.5 s (one wake each).
- **Start-up time** (measured on 2026-11-23, before stage 13): from the U-Boot banner of a PIR wake-up, the broker at 5.6 s, Majestic at 6.1 s, the picture at 10.2 s and the person alert in Home Assistant at 11.8 s. In the dark the picture now waits for night mode (about 1 to 3 s after Majestic answers, observed). What is left is mostly fixed: U-Boot 1.6 s, about 1 s before the kernel's clock starts, OpenIPC's `/init` 0.9 s, the vendor video modules 1.2 to 1.7 s, and Majestic about 3 s from its start to the first picture (1.33 s at a warm restart). Since stage 15 (2026-12-19) the PIR picture no longer waits for Majestic: in the last cold wake-up measured it was taken at about 6.65 s and was in Home Assistant at 8.55 s.
- **The early PIR picture (stage 15)** is taken about 6.65 s after the U-Boot banner, so someone who only walks past is gone by then ([observed once](log.md#a-usable-early-picture-at-night-2026-12-19)). At night it is sharp and grey, and the face of someone who stays in front of the camera at arm's length is recognisable (observed once); under a ceiling lamp it is in colour, slightly pale, and a face a step or two away is recognisable (observed once); a walking person has not been captured with the final exposure yet. Daylight is not tested. If the early picture is missing or invalid, the daemon asks Majestic after 3 s (tested on the host, not seen on the camera).
- **LCD on PIR.** Stage 15 keeps the backlight off until a button preview by loading a changed RAM copy of the vendor board module; it stayed dark on the PIR wake-ups the owner watched. If that module is not the known one, the normal one loads and the screen lights as before.
- **Access on the door.** SSH (stage 16) starts only after a wake-up from the network and needs a working boot, Wi-Fi and broker connection; anything worse needs the UART or the programmer. A login from another network works, about 17 s after the wake-up; the camera may sleep within seconds of the last session ([details](log.md#ssh-after-a-wake-up-from-the-network-2026-12-19)).
- **Sleep.** The camera sleeps after 60 s without activity; while it sleeps, its Home Assistant entities are unavailable (Home Assistant keeps the last battery value in a template sensor). A press of the front button that wakes the camera is consumed by the coprocessor; stages 11, 17 and 18 start the LCD preview after such a wake-up.
- **Battery life in sleep mode is not measured.** Without sleep it was 15 to 18 hours.
- **Snapshot.** 960 × 540 at quality 55 (about 48 KB, about 1 s over the Wi-Fi). Sending a picture blocks the daemon's loop for up to 5 s. The broker's camera ACL has no `homeassistant/image/…` line, so the image discovery message is dropped there; Home Assistant declares the `image` entity by hand.
- **Motion** comes only from the PIR (stage 7); Majestic's video motion detector is off. Missed visitors and false wake-ups over days are not measured.
- **Night pictures.** Majestic switches to night from the sensor gain within about 3 s of its start; the first picture of a wake-up waits for it (stage 13). Observed after a real PIR wake-up in the dark: IR-lit, the person clearly visible, still in colour with a violet cast because Majestic moves the IR-cut filter and lights the LEDs before it switches the picture to grey ([night vision](night-vision.md)).
- **Person detection** runs on the server (two detectors beside Home Assistant), not on the camera: the SoC has one core, about 27 MB of RAM and no neural accelerator. The sample of real visitors is small, so the recall at the door, in the dark or far from the lens is not measured. The person alert is the only phone notification.
- **Live view** (a slide show of 640 × 360 pictures on demand): about 1.9 pictures per second, only while the camera is awake. Not measured during a night snapshot or a Wi-Fi stall.
- **The camera's web interface is an administrator interface.** One account (root), no roles, a web terminal, configuration API, firmware update and factory reset, over HTTP in clear text; RTSP and SSH use the same root password. Anyone who can reach port 80 and knows the password has a root shell. Keep the camera's VLAN closed to everything except what needs it, use a long unique root password (the OpenIPC default is `12345`), and do not give Home Assistant or anything else a credential for it. The snapshot feature exists so that nothing has to. On the unit the web panel is hidden (install guide, step 14).

## Not implemented

- DHCP, automatic Wi-Fi reconnect (an optional watchdog exists, off, and its recovery step is unproven), WPA3, open networks, 5 GHz, SSIDs or passphrases over 31 bytes. Stages 1 and 2 set only the on-link route; stage 3 adds the default route from `gateway=` in `mqtt.conf`.
- Signal strength and access-point information (the factory command exists; it was never sent because new commands to the coprocessor are risky).
- TLS for MQTT.
- **Waking the camera from Home Assistant.** With stage 14 a server can wake the sleeping camera (7.5 to 8.7 s to the broker, ten in a row on 2026-11-24), and the live view starts by itself; Start in Home Assistant's live view triggers it (once observed, 8 s to the broker); the battery cost of the keep-alive is not measured ([waking from the network](remote-wake.md)).
- Audio, the speaker and microphone, the battery fuel gauge beyond the coprocessor's value.
- Over-the-air update, and anything that survives a re-flash.

## Gaps in what is recorded

- **The first OpenIPC flash.** The repository does not record the command sequence used. See [openipc-flash.md](openipc-flash.md).
- **`syslink_bg.ko`.** The binary on the unit (SHA-256 `a21e588b...`, 6,048 bytes) was built from an earlier revision of `syslink_bg.c` that was not kept. The source in `firmware/kernel/syslink-handshake/` is the later revision, which adds a `resume_connected` parameter and builds to a different file (`9a0567e0...`). The shipped binary is the one that ran for days; the later source has only been run from RAM. Consequence: the fallback in `S41doorview-network` that restores the heartbeat driver passes `resume_connected=1`, which the shipped (older) binary does not have, so **that last-resort fallback cannot keep the link alive**: a freshly loaded driver gets no ports and sends no heartbeat ([observed](log.md#recovery-from-a-failed-wi-fi-handshake-2026-12-20), without the parameter), and the coprocessor is then expected to restart the camera. It only matters when both network drivers fail to start.
- **`button-preview`, `vo-live-30`, `libuclibc-compat.so`.** Rebuilds are not bit-identical to the tested binaries; see [building.md](building.md).
- **The sources of earlier stage binaries** are not in the tree any more; `tools/build.sh` takes them from git history (`OLD_SOURCES_COMMIT` in `tools/pins.sh`), so a shallow clone cannot rebuild them.
- **Wi-Fi from a cold neighbour cache** with a second client was not retested systematically after the interrupt driver was introduced.

## Third-party material

- `vo.ko` is a proprietary vendor module from OpenIPC's firmware repository. It is downloaded, never redistributed here.
- `libuclibc-compat.so` is built from OpenIPC's `uclibc-compat` package (MIT).
- The kernel modules declare `MODULE_LICENSE("GPL")`.
- This repository has **no licence file yet.** Add one before publishing (the kernel modules need to remain GPL-compatible).
- Factory firmware, flash dumps and extracted factory files are not included and must not be published.
