#!/usr/bin/env python3
"""vm.py live|disk <name> <seconds> <out> <disk> <iso> <second cd> <kernel> <initrd> <arguments>"""
import json, os, re, shutil, socket, subprocess, sys, time
mode, name, limit, out, disk, iso, more, kernel, initrd, args = sys.argv[1:11]
code, tmp = os.environ["OVMF"], "/var/tmp/iso"
if mode == "live" or not os.path.exists(f"{tmp}/vars.fd"): shutil.copy(code.replace("CODE", "VARS"), f"{tmp}/vars.fd")
if os.path.exists(f"{tmp}/qmp"): os.unlink(f"{tmp}/qmp")
cmd = ["qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-m", "9216" if mode == "live" else "4096", "-smp", "4", "-no-reboot",
    "-display", "none", "-device", "virtio-vga", "-device", "virtio-rng-pci", "-device", "qemu-xhci", "-device", "usb-tablet",
    "-drive", f"if=pflash,format=raw,unit=0,readonly=on,file={code}", "-drive", f"if=pflash,format=raw,unit=1,file={tmp}/vars.fd",
    "-drive", f"file={disk},format=raw,if=none,id=disk,cache=unsafe,discard=unmap", "-device", "nvme,drive=disk,serial=psboot",
    "-nic", "user,model=virtio-net-pci",
    "-serial", f"file:{out}.log", "-serial", f"file:{out}.said", "-qmp", f"unix:{tmp}/qmp,server=on,wait=off"]
# The ISO as the USB drive it would be written to.
if iso: cmd += ["-drive", f"file={iso},format=raw,if=none,id=iso,readonly=on", "-device", "usb-storage,drive=iso"]
if more: cmd += ["-drive", f"file={more},format=raw,if=none,id=more,readonly=on", "-device", "usb-storage,drive=more"]
if kernel: cmd += ["-kernel", kernel, "-append", args]
# The disk with psboot's directory.
boot, smbios = os.environ.get("BOOT"), os.environ.get("SMBIOS")
if boot: cmd += ["-drive", f"file={boot},format=raw,if=none,id=boot,cache=unsafe", "-device", "virtio-blk-pci,drive=boot"]
if smbios: cmd += ["-smbios", smbios]
if initrd: cmd += ["-initrd", initrd]
q = subprocess.Popen(cmd)
for _ in range(50):
    try: s = socket.socket(socket.AF_UNIX); s.connect(f"{tmp}/qmp"); break
    except OSError: time.sleep(0.2)
f = s.makefile("rw"); f.readline()
def qmp(c, **a):
    f.write(json.dumps({"execute": c, "arguments": a}) + "\n"); f.flush()
    while True:
        r = json.loads(f.readline())
        if "return" in r or "error" in r: return r
qmp("qmp_capabilities")
n = 0
def shot(what):
    global n
    n += 1
    p = f"{out}-{n}"
    try: qmp("screendump", filename=p + ".ppm")
    except Exception: return
    time.sleep(1)
    subprocess.run(["convert", p + ".ppm", "-resize", "900x", "-quality", "45", p + ".jpg"]); os.unlink(p + ".ppm")
    print(f"SHOT {mode} {n} {what} at {time.time() - t0:.0f} s", flush=True)
    subprocess.run(f"echo BEGIN-JPG {name}-{mode}-{n}; base64 -w 500 {p}.jpg; echo END-JPG", shell=True)
def key(*k): qmp("send-key", keys=[{"type": "qcode", "data": x} for x in k]); time.sleep(0.12)
def said():
    try: return open(f"{out}.said", errors="replace").read()
    except OSError: return ""
def text(s):
    for c in s: key({"-": "minus", " ": "spc"}.get(c, c))
def calamares():
    shot("welcome")
    for page in ("location", "keyboard", "partition", "users"): key("alt", "n"); time.sleep(6); shot(page)
    text("tester"); key("tab"); key("tab"); key("tab"); text("correct-horse-7"); key("tab"); text("correct-horse-7"); time.sleep(3); shot("users filled")
    key("alt", "n"); time.sleep(5); shot("summary")
    key("alt", "i"); time.sleep(4); shot("sure"); key("alt", "i"); time.sleep(20); shot("installing")
steps = [x.split("=", 1) for x in os.environ.get("STEPS", "").split(";") if x]
t0 = last = stepped = time.time(); done = set(); at = 0
while q.poll() is None and time.time() - t0 < int(limit):
    time.sleep(1); s = said()
    if steps and steps[0][0] in open(f"{out}.log", errors="replace").read():
        what, keys = steps.pop(0); stepped = time.time(); time.sleep(3); shot(what)
        for k in keys.split(): key(k); time.sleep(0.6)
    if (steps or os.environ.get('STEPS') and 'PSBOOT-TEST' not in s) and time.time() - stepped > 240: print('STUCK before', steps[:1]); break
    if len(s) > at: sys.stdout.write(s[at:]); sys.stdout.flush(); at = len(s)
    if "SHOT" in s and "s" not in done: done.add("s"); shot("desktop"); last = time.time()
    if "CALAMARES" in s and "c" not in done: done.add("c"); calamares(); last = time.time()
    if time.time() - last > (200 if mode == "live" else 80): last = time.time(); shot("later")
over = q.poll() is None
if over: shot("at the end")
q.kill()
s = said(); sys.stdout.write(s[at:])
log = re.sub(r"\x1b(\[[0-9;?>=]*[a-zA-Z]|\][^\x07\x1b]*(\x07|\x1b\\)|[=>()][B0]?)", "", open(f"{out}.log", errors="replace").read()).replace("\r", "")
print("\n".join(l for l in log.split("\n") if re.search(r"psboot: |psboot-kernel|Command line:|FAILED|Unable to|panic", l))[:5000])
print(f"VM {mode} {'TIMEOUT' if over else 'ended'} after {time.time() - t0:.0f} s")
if over or mode == "disk" and "PSBOOT-TEST done" not in s or "PSBOOT-TEST" not in s: print("--- the console's end"); print(log[-6000:])
