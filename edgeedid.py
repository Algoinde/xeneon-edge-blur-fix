#!/usr/bin/env python3
import argparse, os, re, subprocess, sys, time

MFG_PRODUCT = bytes.fromhex("0e5800ed")
ORIGINAL_DTD = bytes.fromhex("e83500a6a0d07820302085006c711000001a")
FIX = dict(ha=2560, hfp=220, hs=80, hbp=440, va=719, vfp=5, vs=5, vbp=20, pclk_khz=148300, hpos=True, vpos=True)

def make_dtd(t, size_bytes):
    """18-byte detailed timing descriptor; size_bytes = the original's bytes 12-14 (image size in mm)."""
    hb, vb = t["hfp"] + t["hs"] + t["hbp"], t["vfp"] + t["vs"] + t["vbp"]
    p = t["pclk_khz"] // 10
    d = bytearray(18)
    d[0:2] = p.to_bytes(2, "little")
    d[2], d[3], d[4] = t["ha"] & 255, hb & 255, ((t["ha"] >> 8) << 4) | (hb >> 8)
    d[5], d[6], d[7] = t["va"] & 255, vb & 255, ((t["va"] >> 8) << 4) | (vb >> 8)
    d[8], d[9] = t["hfp"] & 255, t["hs"] & 255
    d[10] = ((t["vfp"] & 15) << 4) | (t["vs"] & 15)
    d[11] = ((t["hfp"] >> 8) << 6) | ((t["hs"] >> 8) << 4) | ((t["vfp"] >> 4) << 2) | (t["vs"] >> 4)
    d[12:15] = size_bytes
    d[17] = 0x18 | (4 if t["vpos"] else 0) | (2 if t["hpos"] else 0)
    return bytes(d)

def decode_dtd(d):
    pclk = int.from_bytes(d[0:2], "little") * 10  # kHz
    ha, hb = d[2] | (d[4] >> 4) << 8, d[3] | (d[4] & 15) << 8
    va, vb = d[5] | (d[7] >> 4) << 8, d[6] | (d[7] & 15) << 8
    ht, vt = ha + hb, va + vb
    return f"{ha}x{va}, total {ht}x{vt}, {pclk/1000:.2f} MHz, {pclk/ht:.2f} kHz, {pclk*1000/(ht*vt):.2f} Hz"

def checksum_ok(blk): return sum(blk[:128]) % 256 == 0
def fix_checksum(e, block=0): e[block * 128 + 127] = (-sum(e[block * 128: block * 128 + 127])) & 255

def classify(e):
    if len(e) < 128 or e[:8] != bytes.fromhex("00ffffffffffff00"): return "not an EDID"
    if e[8:12] != MFG_PRODUCT: return "not a XENEON EDGE EDID"
    dtd = bytes(e[54:72])
    if dtd == ORIGINAL_DTD: return "original"
    if dtd == make_dtd(FIX, dtd[12:15]): return "patched"
    return "unknown"

def strip_serial(e):
    """Blank the unit's serial number: the numeric field and the serial-number text descriptor (tag 0xFF)."""
    e = bytearray(e)
    e[12:16] = b"\x00\x00\x00\x00"
    for off in (54, 72, 90, 108):
        if e[off:off + 3] == b"\x00\x00\x00" and e[off + 3] == 0xFF:
            e[off + 5:off + 18] = b"0\n" + b" " * 11
    fix_checksum(e, 0)
    return bytes(e)

def patch(e, strip=False):
    e = bytearray(e)
    e[54:72] = make_dtd(FIX, bytes(e[66:69]))
    fix_checksum(e, 0)
    return strip_serial(e) if strip else bytes(e)

def describe(e):
    print(f"EDID {len(e)} bytes, block 0 checksum {'ok' if checksum_ok(e) else 'BAD'}")
    print(f"  first timing: {decode_dtd(e[54:72])}")
    for off in (72, 90, 108):
        if e[off:off + 3] == b"\x00\x00\x00" and e[off + 3] in (0xFC, 0xFF):
            label = "name" if e[off + 3] == 0xFC else "serial"
            text = e[off + 5:off + 18].split(b"\n")[0].rstrip(b" \x00").decode("ascii", "replace")
            print(f"  {label}: {text}")
    print(f"  status: {classify(e)}")


def read_from_os():
    """Return (edid bytes, where), or exit with a hint."""
    if sys.platform == "win32":
        path, e = win_present_instance()
        return e, "registry " + path.split("Enum\\")[1]
    if sys.platform.startswith("linux"):
        found = []
        for name in sorted(os.listdir("/sys/class/drm")):
            p = f"/sys/class/drm/{name}/edid"
            try: e = open(p, "rb").read()
            except OSError: continue
            if len(e) >= 128 and e[8:12] == MFG_PRODUCT: found.append((e, p))
        if len(found) == 1: return found[0]
        sys.exit("XENEON EDGE not found in /sys/class/drm; is it connected? Use --from FILE" if not found
                 else f"several XENEON EDGEs connected ({', '.join(p for _, p in found)}); use --from FILE")
    if sys.platform == "darwin":
        out = subprocess.run(["ioreg", "-lw0"], capture_output=True, text=True).stdout
        blobs = {bytes.fromhex(h) for h in re.findall(r'"(?:IODisplayEDID|EDID)" = <([0-9a-fA-F]+)>', out)}
        found = [b for b in blobs if len(b) >= 128 and b[8:12] == MFG_PRODUCT]
        if len(found) == 1: return found[0], "ioreg"
        sys.exit("could not read the EDID from ioreg; export it (e.g. BetterDisplay) and use --from FILE" if not found
                 else "several XENEON EDGE EDIDs in ioreg; use --from FILE")
    sys.exit("unsupported OS; use --from FILE")

def load(args):
    if args.source:
        e = open(args.source, "rb").read()
        if len(e) not in (128, 256, 384, 512):
            try: e = bytes.fromhex(re.sub(r"[^0-9a-fA-F]", "", e.decode("ascii")))
            except (UnicodeDecodeError, ValueError): pass
        return e, args.source
    return read_from_os()


DISPLAY_KEY = r"SYSTEM\CurrentControlSet\Enum\DISPLAY\CRXED00"

def win_instances():
    import winreg
    try: k = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, DISPLAY_KEY)
    except FileNotFoundError: return []
    out, i = [], 0
    while True:
        try: out.append(DISPLAY_KEY + "\\" + winreg.EnumKey(k, i))
        except OSError: return out
        i += 1

def win_is_present(path):
    import ctypes
    from ctypes import wintypes
    dn = wintypes.DWORD()
    return ctypes.windll.cfgmgr32.CM_Locate_DevNodeW(ctypes.byref(dn), path.split("Enum\\", 1)[1], 0) == 0

def win_present_instance():
    import winreg
    present = [p for p in win_instances() if win_is_present(p)]
    if len(present) != 1:
        sys.exit("XENEON EDGE (CRXED00) is not connected" if not present else
                 f"several connected XENEON EDGE instances: {present}")
    with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, present[0] + r"\Device Parameters") as k:
        return present[0], bytes(winreg.QueryValueEx(k, "EDID")[0])

def win_restart_display(path):
    """Make Windows re-read the EDID by restarting the graphics adapter the monitor hangs off (what CRU's restart64
    does). Restarting only the monitor device is not enough: the graphics driver keeps the EDID it read."""
    inst = path.split("Enum\\", 1)[1]
    ps = (f"(Get-PnpDeviceProperty -InstanceId '{inst}' -KeyName DEVPKEY_Device_Parent).Data")
    parent = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True).stdout.strip()
    if not parent.upper().startswith("PCI\\"):
        print(f"could not find the graphics adapter (got {parent!r})"); return False
    print("restarting the graphics adapter (screens go black for a few seconds)...", flush=True)
    r = subprocess.run(["pnputil", "/restart-device", parent], capture_output=True, text=True)
    if r.returncode != 0: print(r.stdout.strip() or r.stderr.strip()); return False
    for _ in range(15):
        time.sleep(1)
        if win_edge_screen(): break
    time.sleep(2)
    return True

def win_apply(e):
    import winreg
    path, _ = win_present_instance()
    with winreg.CreateKeyEx(winreg.HKEY_LOCAL_MACHINE, path + r"\Device Parameters\EDID_OVERRIDE", 0,
                            winreg.KEY_SET_VALUE) as k:
        for n in range(len(e) // 128):
            winreg.SetValueEx(k, str(n), 0, winreg.REG_BINARY, e[n * 128:(n + 1) * 128])
    print("override written for", path.split("Enum\\")[1])
    return path

def win_remove():
    import winreg
    removed = 0
    for path in win_instances():
        try: winreg.DeleteKey(winreg.HKEY_LOCAL_MACHINE, path + r"\Device Parameters\EDID_OVERRIDE"); removed += 1
        except FileNotFoundError: pass
    print(f"removed {removed} override(s)")
    present = [p for p in win_instances() if win_is_present(p)]
    return present[0] if present else None

def win_edge_screen():
    """(width, height, measured kHz, Hz) of the XENEON EDGE, from the desktop and its DDC/CI timing report."""
    import ctypes
    from ctypes import wintypes
    u, dx = ctypes.windll.user32, ctypes.windll.dxva2
    u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
    class PM(ctypes.Structure): _fields_ = [("h", wintypes.HANDLE), ("d", wintypes.WCHAR * 128)]
    class MI(ctypes.Structure): _fields_ = [("cb", wintypes.DWORD), ("r", wintypes.RECT), ("w", wintypes.RECT), ("f", wintypes.DWORD), ("dev", wintypes.WCHAR * 32)]
    found = []
    @ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HMONITOR, wintypes.HDC, ctypes.c_void_p, wintypes.LPARAM)
    def cb(hm, hdc, rc, lp):
        mi = MI(); mi.cb = ctypes.sizeof(mi); u.GetMonitorInfoW(hm, ctypes.byref(mi))
        w, h = mi.r.right - mi.r.left, mi.r.bottom - mi.r.top
        if w != 2560 or not 700 <= h <= 740: return True
        n = wintypes.DWORD(); dx.GetNumberOfPhysicalMonitorsFromHMONITOR(hm, ctypes.byref(n))
        arr = (PM * n.value)(); dx.GetPhysicalMonitorsFromHMONITOR(hm, n, arr)
        vals = {}
        for c in (0xAC, 0xAE):
            cur, mx = wintypes.DWORD(), wintypes.DWORD()
            if arr and dx.GetVCPFeatureAndVCPFeatureReply(arr[0].h, c, None, ctypes.byref(cur), ctypes.byref(mx)):
                vals[c] = cur.value
        found.append((w, h, vals.get(0xAC, 0) / 1000, vals.get(0xAE, 0) / 100))
        return True
    u.EnumDisplayMonitors(None, None, cb, 0)
    return found[0] if found else None

def win_check():
    s = win_edge_screen()
    if not s: print("XENEON EDGE desktop (2560 wide) not found"); return False
    w, h, khz, hz = s
    print(f"desktop {w}x{h}; monitor receives " + (f"{khz:.2f} kHz / {hz:.2f} Hz" if khz else "(DDC/CI not answering)"))
    good = h == 719 and (not khz or abs(khz - 44.94) < 0.1)
    print("fixed timing active" if good else "fixed timing NOT active" + (" (still the original)" if h == 720 else ""))
    return good

def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("info", "patch", "apply"):
        p = sub.add_parser(name); p.add_argument("--from", dest="source", metavar="FILE")
        if name != "info": p.add_argument("--force", action="store_true", help="patch even an unrecognised EDID")
    sub.choices["patch"].add_argument("-o", "--out", required=True)
    sub.choices["patch"].add_argument("--strip-serial", action="store_true", help="blank the unit serial number")
    sub.add_parser("remove"); sub.add_parser("timing"); sub.add_parser("help")
    args = ap.parse_args()

    if args.cmd == "help": print(__doc__); return
    if args.cmd in ("timing", "remove", "apply") and sys.platform != "win32":
        sys.exit(f"'{args.cmd}' is Windows-only; on other systems use 'patch' and the README's instructions")
    if args.cmd == "timing": sys.exit(0 if win_check() else 1)
    if args.cmd == "remove":
        path = win_remove()
        if path: win_restart_display(path); win_check()
        return

    e, where = load(args)
    print(f"read from {where}")
    if classify(e) == "not an EDID": sys.exit("refusing: that is not an EDID (expected 128-512 bytes, binary or hex)")
    describe(e)
    if args.cmd == "info": return
    state = classify(e)
    if state in ("not an EDID", "not a XENEON EDGE EDID"): sys.exit(f"refusing: {state}")
    if state == "patched" and args.cmd == "patch" and not args.strip_serial: print("already patched; writing it unchanged")
    if state == "unknown" and not args.force:
        sys.exit("refusing: the first timing is neither the known original nor the fix, so this unit may have a "
                 "different firmware. Please open an issue with the output of 'info'; --force patches anyway.")
    new = patch(e, getattr(args, "strip_serial", False))
    print(f"patched first timing: {decode_dtd(new[54:72])}")
    if args.cmd == "patch":
        open(args.out, "wb").write(new); print(f"wrote {args.out}"); return
    path = win_apply(new)
    if win_restart_display(path) and win_check(): return
    print("If the desktop is still 2560x720, reboot (or run CRU's restart64.exe) to make Windows re-read the EDID.")

if __name__ == "__main__":
    main()
