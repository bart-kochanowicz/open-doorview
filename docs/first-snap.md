# A faster first picture: `first-snap`

**Observed on one unit (2026-12-19).** [Stage 15](install-guide.md) runs this program at a PIR wake-up, before Majestic, and the MQTT daemon publishes its picture. In the last cold wake-up the picture was taken about 6.65 s after the U-Boot banner and was in Home Assistant at 8.55 s, [sharp and evenly lit at night](log.md#a-usable-early-picture-at-night-2026-12-19), but the person had already walked past. A warm start takes 183 to 192 ms to the first 1080p JPEG. [Stage 18](#stage-18) takes the picture at about 6.1 s, and at about 5.5 s with the [experimental kernel](building.md#experimental-kernel) (one wake each).

## The question

After a PIR wake-up the snapshot is the slowest step that is still ours to change. Majestic needs about 3 s from its start to the first picture at a cold start, and 1.33 s at a warm restart. Its resolution, slow shutter and frame rate change that by at most 0.12 s (observed on the unit, see [known limits](known-limits.md)). Majestic also starts things the camera does not need for that picture: its HTTP server, the stream encoders and the configuration parser. The difference between a cold start and a warm restart suggests that the vendor pipeline's first set-up costs most of the time, not Majestic itself. That is an assumption until it has been measured. `first-snap` measures it.

## What the program does

[`firmware/userland/capture/first-snap.c`](../firmware/userland/capture/first-snap.c) sets up only what one JPEG needs:

1. the buffers and the system;
2. the MIPI receiver and the sensor clock and reset;
3. VI;
4. the sensor library and the 3A libraries;
5. the ISP;
6. VPSS;
7. the ISP thread;
8. a JPEG channel with mini-buffer mode enabled explicitly. Without it the cold encoder rejected the stream buffer (0xa0088003).

Without `-a` it writes the first N pictures to `/tmp/first-snap-<n>.jpg`. For every step and every picture it prints the time since boot (the clock of the kernel log, so the lines match `dmesg`) and the time since its own start. After every picture it also prints the ISP's exposure state: the mean luma, the histogram error, the exposure values and the ISO.

Each picture has a time. Its exposure values show from which frame on the picture is usable (the automatic exposure starts from a default and needs some frames to settle). Together the two give the answer.

- **Sources of the parameters.** The pipeline order and the structure fields follow OpenIPC's divinus streamer (MIT licence, its `hal/hisi/v4_hal.c` for the Hi3516EV200 family, which includes GK7205V200 and GK7202V300). The sensor values come from `/etc/sensors/gc2053_i2c_1080p.ini` in the OpenIPC root file system on the camera: two MIPI lanes (0 and 2), RAW10, 1920 × 1080 and RGGB. The sensor sits on I2C bus 0, which is also the sensor library's default bus.
- **Headers and libraries.** The headers are those of `OpenIPC/openhisilicon` at the pinned commit. The vendor libraries are linked as load-time dependencies, as Majestic links them (`readelf -d` of Majestic: `libgk_api`, `libgk_isp`, `libgk_ae`, `libgk_awb`, the audio libraries `libupvqe`, `libdnvqe` and `libvoice_engine`, `libldci`, `libdehaze`, `libdrc`, `libir_auto` and `libsecurec`); only the sensor library is opened with `dlopen`. Three uClibc symbols they use come from the compatibility library of stage 2, so the program runs with `LD_LIBRARY_PATH=/etc/doorview-lcd`. That library is linked **after** the vendor libraries, so that `libsecurec`'s `snprintf_s` and its other `_s` functions win, as in Majestic (see [the cause of the crash](#the-cause-of-the-crash-2026-12-10)); the program refuses to start if they do not. The vendor libraries are not in the repository.
- **Image tuning.** The noise profile `/etc/sensors/iq/gc2053.ini` is **not** loaded, so the pictures use the sensor library's default tuning. They can be noisier at night than Majestic's.
- **Initial exposure.** `-e <file>` hands the last exposure (the `state:` line of an earlier run) to the sensor library's `pfnSetInit` before the ISP starts. The automatic exposure can then start near the right value instead of from its default. The GC2053 library used the supplied exposure in one warm test. Pass only the seven numbers after the label.

```
first-snap [-n pictures] [-w width] [-h height] [-q quality] [-f fps] [-o prefix] [-e exposure-file] [-a ir-gpio-value-file] [-l preview-seconds]
defaults:  -n 5 -w 1280 -h 720 -q 55 -f 30 -o /tmp/first-snap
```

## Building

`tools/build.sh` builds it next to `vo-live-30` when `build/rootfs-libs/` holds the OpenIPC `libc.so` and the vendor libraries (`tools/extract-rootfs-libs.sh` extracts them from the flashed image). The output is `build/out/userland/first-snap`. The tested hash is in `firmware/EXPECTED-BUILDS.txt`.

## How to measure it (needs the camera on the UART; RAM only)

This writes nothing to flash and needs no installer.

1. Upload the binary with `tools/upload-archive.py` (it lands in `/tmp/doorview-upload`).
2. Keep the camera awake: `touch /tmp/doorview-stay-awake`.
3. Stop Majestic: `killall majestic`, then wait until `pidof majestic` prints nothing.
4. Run `LD_LIBRARY_PATH=/etc/doorview-lcd /tmp/doorview-upload/first-snap -n 10 -w 1920 -h 1080` and keep its output.
5. Copy one or two pictures back to look at them. Then run it again with `-e` and a file containing only the seven numbers after `state:`.
6. Start Majestic again (`/etc/init.d/S95majestic start`) and verify that it serves a JPEG. Remove `/tmp/doorview-stay-awake` if you created it.

What this measures is a **warm** start: Majestic has already set up the sensor and the vendor modules once since the boot. Compare it with Majestic's 1.33 s at a warm restart. A **cold** measurement means Majestic must not start at boot, which needs a changed start-up script on the overlay. That is a flash write and needs the owner's approval first. The temporary PIR test ran after `S70vendor` and before `S95majestic`. The network started in parallel.

## First runs on the unit (2026-11-23)

Observed, warm (Majestic stopped with `killall`), from `/tmp`, nothing written to flash:

1. Opening the vendor libraries one by one with `dlopen` fails: musl reports unresolved symbols (`__fgetc_unlocked` in `libsecurec`, `AUDIO_UPVQE_Destroy` in `libgk_api`, `IO_READ16` in `libdehaze`). The libraries need each other in a cycle (`libgk_isp` and dehaze/drc/ldci) through relocations that musl does not defer. Linking them as load-time dependencies, as Majestic does, fixes this.
2. `GK_API_SYS_Exit`, `GK_API_VB_Exit`, `GK_API_VB_SetConfig` and `GK_API_VB_Init` return 0; **`GK_API_SYS_Init` then crashes** with a NULL dereference (fault address `0x10`) inside musl's `vfprintf`, called from code in the dynamic linker. Moving the program's own output off musl's stdio (it writes with `write(2)` now) and defining `printf`, `puts` and `fprintf` as Majestic does (Majestic exports its own `printf`, `puts` and `mmap`) did not change it.

Majestic started again normally after every run.

## The cause of the crash (2026-12-10)

From the disassembly of the vendor libraries in the OpenIPC image that was flashed (`libgk_api.so`, `libsecurec.so`) and of the stage 2 compatibility library, and reproduced under ARM emulation (`qemu-user` through Docker, the OpenIPC root file system as the container image): a small program that calls `MPI_AENC_VoiceInit` directly segfaults when it links the compatibility library first and returns 0 when it links it last. The fixed build subsequently passed system initialization on the unit.

- `GK_API_SYS_Init` is `MPI_SYS_Init`. After the system ioctls it calls `MPI_AUDIO_Init`, which calls `MPI_AENC_Init` and then `MPI_AENC_VoiceInit`. That function builds names with Huawei securec's `snprintf_s(dest, destMax, count, format, ...)`, with `count` = 16.
- `libuclibc-compat.so` (stage 2) also defines `snprintf_s`, but with the C11 arguments `(dest, size, format, ...)`, and passes its third argument to `vsnprintf` as the format.
- The build linked the compatibility library **before** the vendor libraries, so musl bound the vendor libraries' `snprintf_s` to it. `vsnprintf` then read its format at address 16: the crash at `0x10` inside `vfprintf`, called from musl's `libc.so` (which is also the dynamic linker). Defining `printf` or `fprintf` could not change that, which matches what was observed.
- Majestic does not load the compatibility library: it defines `__fgetc_unlocked`, `_stdlib_mb_cur_max`, `__ctype_b`, `mmap`, `printf` and `puts` itself, so its vendor libraries get `libsecurec`'s `snprintf_s`.

The fix: `tools/build-in-container.sh` links the compatibility library after the vendor libraries. In addition `first-snap` checks at its start that `snprintf_s`, `memcpy_s`, `memmove_s`, `memset_s` and `strncpy_s` resolve to `libsecurec` and stops with a message if not. Under emulation the fixed build passes that check and stops at the first device it opens (there is no `/dev/sys`); a build with the old order stops at the check.

## Risks

- **Bad parameters.** If a parameter is wrong (a MIPI or VI attribute, the I2C bus), the expected result is an error code at that step, or a `picture timeout` after 3 s. The program then tears the pipeline down so that Majestic can start again.
- **A hung SoC.** A wrong setting could also hang the SoC. A reboot or the power button recovers it; nothing persistent is touched.
- **Coprocessor.** The program sends no command to the Wi-Fi/battery coprocessor.

## How stage 15 uses it

1. `rcS` creates `/tmp/doorview-early/pending` if the wake-up reason is `pir`. Any other start skips the capture.
2. After `S70vendor`, [`early-snap.sh`](../firmware/stage15-early-snapshot/payload/etc/doorview/early-snap.sh) runs `first-snap -a` at 960 × 540. It starts with a night exposure: 15 ms against motion blur and a gain of 62. If the second reading is dark it switches the IR LEDs on (GPIO 8) and the JPEG to grey, and keeps the picture 4 frames later. If the scene is bright it corrects the exposure, 7 frames per step. It renames the kept picture to `snapshot.jpg` at once, then shuts the pipeline down; the script restores GPIO 8. Majestic starts afterwards, whether or not this worked.
3. Meanwhile the network and the daemon start. The daemon claims `pending`, checks the JPEG and publishes it to the usual snapshot topic. After 3 s without a valid picture it asks Majestic.

Scaled sizes take the picture from VPSS channel 1 and keep channel 0 at full size; with channel 0 alone the capture timed out.

## Stage 18

After a valid GPIO handshake, `S39doorview` starts board setup during SDIO enumeration. On the checked 64 MiB unit `fast-video.sh` loads the sensor, ISP, JPEG and watchdog dependencies first. H.264, H.265, IVE, PWM, SPI, ADC and cipher wait until capture finishes. A failed board check or driver load returns to `S70vendor`.

The PIR path only writes the selected JPEG. At an initial luma of zero the program increases gain while the LEDs settle. Nonzero readings use the stage 15 thresholds. On a button wake the [panel wrapper](lcd-and-button.md#direct-preview-in-stage-18) supplies `-l 32` and the pin and stop markers. The JPEG encoder then requests 4 fps while the panel follows the sensor. Only one program owns the ISP at a time.

## What is left to gain

- **Bright scenes** need one to three corrections of about 0.23 s each. Starting nearer to daylight would need to know the time of day or the last exposure, and the camera keeps neither while it sleeps.
- **Sending** takes about 1 s, and about 2.4 s pass before the kernel clock starts.
- **Noise:** the pictures use the sensor library's default tuning.

The measurements behind the exposure are in the [work log](log.md#a-usable-early-picture-at-night-2026-12-19).
