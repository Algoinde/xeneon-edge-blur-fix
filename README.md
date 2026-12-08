# XENEON EDGE sharpness fix (EDID timing patch)

<img width="1280" height="960" alt="image_c393795edef8ed99" src="https://github.com/user-attachments/assets/255b9b0c-61f5-43d5-b3d5-b6a3f732f50f" />

Some batches of Corsair XENEON EDGE (14.5" 2560×720 touch panel) are (most likely) 2560x719, but do not advertise themselves as such. As a result, they're horribly blurry. Firmware updates, trying other cables, HDMI instead of DisplayPort cable that goes with it, USB-C and trying various OSD settings make no change.

This script in this repo fixes it by providing a corrected EDID to the system, so it sends the monitor the needed signal timings for the scaler to map it 1:1 to the panel. The result is perfectly sharp, at a loss of a single pixel of vertical resolution.

> [!WARNING]
> Not affiliated with or endorsed by Corsair. Tested only on mine (firmware 0501V_RC21) on Windows 11 and macOS.

> [!NOTE]
> If yours behaves differently, please open an issue with the output of `edgeedid info`.

## What (I think) is actually wrong with it

A video signal is sent one row at a time. Each row has 2560 visible pixels plus some invisible *blanking* area (which consists of front porch, sync pulse, back porch), and each frame has visible rows and pixels somewhere in this signal area, plus some blank rows and pixels. These numbers make up the signal timing. The monitor's EDID (a 256-byte description of the signal the device wants) has the timing data in it.

Between the cable and the panel there's a scaler chip inside of the device, which finds the picture inside the signal and then stretches it to fit the 2560×720 panel. If it detects a wrong size (say, a pixel or a row off, like in our case), it resamples the whole image. This is what causes the banding: where the pixels line up they're sharp, and where they don't you get a wave of blur.

On my Xeneon Edge, specifically:

- Horizontal: If you drive it at the default EDID timing (2726×840, 138 MHz, 60.27 Hz), the signal gets resampled by the scaler. If you instead use TV-standard 1280-pixel timing (with the horizontal numbers doubled), it maps 1:1 with no issue.
- Vertical: The horizontal timing solves the x-banding, but the vertical one is still off by exactly one row: 720 rows show one blurry band, 721 show two, and 719 maps 1:1. I tried different vertical porches, different vertical total or flipping sync polarity, which didn't help (and it also broke the horizontal in turn).

Either the scaler thinks there's one row too many, or the panel legitimately does only have 719 rows in it. I couldn't find 720th one on mine, even staring at it really close, so for practical purposes it only has 719 rows.

### The actual timing that fixes it

| | Visible | Front porch | Sync | Back porch | Total | Sync polarity |
|---|---|---|---|---|---|---|
| Horizontal | 2560 | 220 | 80 | 440 | 3300 | + |
| Vertical | 719 | 5 | 5 | 20 | 749 | + |

Pixel clock 148.30 MHz, which lines up with 60hz exactly.

## Files for the fix

| File | |
|---|---|
| `edgeedid` [(Releases ->)](https://github.com/Algoinde/xeneon-edge-blur-fix/releases/tag/v1.0.0) | The patcher for Windows, Linux and macOS. |
| `edid/xeneon-edge-original.bin` | Stock EDID from my panel, just in case. Note: I removed my panel's serial number from it. |
| `edid/xeneon-edge-2560x719.bin` | Edited EDID from my Edge that you can apply (also no serial). Patching is preferred if you want to use iCUE, because there are reports that iCUE doesn't want to work without a serial in the EDID. |
| `zig` folder | Source code for the tool binaries (Zig 0.17.0): `zig build release` makes all four. |
| `edgeedid.py` | My research/test script if you don't want to run the binary, same commands as the exe |

The patcher only targets EDID with the preferred timing of the known stock one. If yours is different (a different firmware?), it'll complain so you don't accidentally override something else. `--force` patches anyway if you want to try. It can't actually brick the panel itself, it only changes the override in your system. Patcher is preferred, because it'll patch what your panel provided, my unit could be different in some ways.


## How to apply

There's several ways to apply an EDID.

### Windows

Just run `edgeedid-windows-x64.exe` binary from Releases. It'll ask you for admin rights and apply the patch. You can also run it from the command line:

```
edgeedid - Xeneon Edge EDID fix

usage:
	edgeedid help								this.
	edgeedid info [--from FILE]					show EDID info: patched, stock or unknown
	edgeedid apply  [--from FILE] [--force]
												win: install the EDID override
	edgeedid remove								win: remove the override
	edgeedid timing								win: show the current monitor timing
	edgeedid patch [--from FILE] -o OUT.bin [--strip-serial] [--force]
												produce a patched EDID file (for CRU, BetterDisplay, etc)

Without --from, the EDID is read from the connected Edge. On Windows you can just double-click the file.
Not affiliated with Corsair.
```

This writes a Windows EDID override to the registry (`HKLM\SYSTEM\CurrentControlSet\Enum\DISPLAY\CRXED00\<instance>\Device Parameters\EDID_OVERRIDE`), then it **will restart the GPU**. All your screens will go black for a few seconds!

The override will get remembered under the device & port combination. Re-run the tool after moving the monitor to another port or after a reinstall.

You can also use existing tools:

**Custom Resolution Utility:** Select the Xeneon Edge, then either use `Import` to load
your own patched file (or the example `edid/xeneon-edge-2560x719.bin` - iCUE may stop working if you go this route because of no serial), or edit the existing resolution: choose *Manual* timing, enter the values from the table above. After that run `restart64.exe`.

**NVIDIA / AMD / Intel custom resolutions:** it didn't work on my Nvidia GPU. You can try.

### macOS

`./edgeedid-macos-arm64 patch -o edge-fixed.bin` can produce a file on macOS too. If that fails, export the EDID from BetterDisplay and pass it to `--from`.

(you may need to `xattr -d com.apple.quarantine edgeedid-macos-arm64` in the terminal first for the tool to work)

**BetterDisplay (I tested this):** The EDID override feature (it's a paid Pro feature, but there's a trial) allows you to import a `.bin` file. At the very bottom of the settings window for the screen, there's an EDID section. In there, import your patched file, then click `Apply EDID`. `system_profiler SPDisplaysDataType | grep -A3 -i xeneon` after that should show 2560 x 719.

You can also import `edid/xeneon-edge-2560x719.bin`, as it doesn't matter if iCUE works or not, you're on macOS anyway.

**SwitchResX:** I know it supports custom timings, so you can enter the table values. I have not tested this.

### Linux

Find the connector name: `ls /sys/class/drm` shows something like `card1-DP-2`, so the connector is `DP-2`.

I don't have a Linux system, so this part is LLM-suggested, feel free to correct:

**Kernel EDID override (any desktop, X11 or Wayland):**

```
sudo mkdir -p /usr/lib/firmware/edid
sudo cp edid/xeneon-edge-2560x719.bin /usr/lib/firmware/edid/
# add to the kernel command line, then reboot:
drm.edid_firmware=DP-2:edid/xeneon-edge-2560x719.bin
```

If your graphics driver loads early from the initramfs, the file has to be in the initramfs too (mkinitcpio:
`FILES=(...)`, dracut: `install_items+=`).

**X11 (xrandr):**

```
xrandr --newmode "2560x719_60.00" 148.30 2560 2780 2860 3300 719 724 729 749 +hsync +vsync
xrandr --addmode DP-2 2560x719_60.00
xrandr --output DP-2 --mode 2560x719_60.00
```

**Sway / Hyprland:** both accept a modeline in their output/monitor configuration:

```
Modeline "2560x719_60.00" 148.30 2560 2780 2860 3300 719 724 729 749 +hsync +vsync
```

### Not recommended: writing the EDID into the monitor

Some tools can write a new EDID into the monitor itself. Don't, because this may actually brick it and I don't want to be responsible. If you do and it works, do tell.

## How to check if it actually works

1. Open this in a new tab, at 100% zoom:
![Checker](https://github.com/Algoinde/xeneon-edge-blur-fix/blob/master/checker.png?raw=true)
3. Move browser window to the Xeneon and go full screen (F11)

You should not see any vertical lines or a band through the middle, it should just look ewven and gray-ish.

## Related

- **Touch input goes to the wrong screen on Windows:** Win+R, `MultiDigiMon.exe -touch`, press Enter until the text goes to Edge, then touch it there.
- **The EDGE has no buttons**, but its on-screen menu can be popped over USB: see
  [lunetics/corsair-xeneon-edge-ctl](https://github.com/lunetics/corsair-xeneon-edge-ctl).
