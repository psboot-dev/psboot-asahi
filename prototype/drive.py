#!/usr/bin/env python3
"""Boot the disk by psboot in QEMU, log in on the serial console as the first user, run check.sh by sudo.
Usage: drive.py <name> minimal|desktop|own <kernel's release wanted> <disk> <psboot.efi> <out> <psboot's options>"""
import json, os, re, shutil, socket, subprocess, sys, time
name, kind, want, disk, efi, out, more = sys.argv[1:8]
user, password = os.environ["NEW_USER"], os.environ["PASSWORD"]
code = os.environ["OVMF"]
tmp = "/var/tmp/proto"
shutil.copy(code.replace("CODE", "VARS"), f"{tmp}/vars.fd")
for s in ("tty", "qmp"):
    if os.path.exists(f"{tmp}/{s}"): os.unlink(f"{tmp}/{s}")
q = subprocess.Popen(["qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-m", "6144" if kind == "desktop" else "4096",
    "-smp", "4", "-no-reboot", "-display", "none", "-device", "virtio-vga", "-device", "virtio-rng-pci",
    "-drive", f"if=pflash,format=raw,unit=0,readonly=on,file={code}", "-drive", f"if=pflash,format=raw,unit=1,file={tmp}/vars.fd",
    "-drive", f"file={disk},format=raw,if=none,id=disk,cache=unsafe", "-device", "nvme,drive=disk,serial=psboot",
    "-nic", "user,model=virtio-net-pci", "-kernel", efi,
    "-chardev", f"socket,id=tty,path={tmp}/tty,server=on,wait=off", "-serial", "chardev:tty",
    "-qmp", f"unix:{tmp}/qmp,server=on,wait=off",
    "-append", f"console=ttyS0 panic=-1 printk.time=1 psboot.quiet=0 {more} systemd.show_status=1"])
def sock(path):
    for _ in range(50):
        try:
            s = socket.socket(socket.AF_UNIX); s.connect(path); return s
        except OSError: time.sleep(0.1)
    raise SystemExit(f"no {path}")
tty, qmp = sock(f"{tmp}/tty"), sock(f"{tmp}/qmp")
tty.settimeout(1)
seen = ""
def clean(s): return re.sub(r"\x1b(\[[0-9;?>=]*[a-zA-Z]|\][^\x07\x1b]*(\x07|\x1b\\)|[=>()][B0]?)", "", s).replace("\r", "")
def until(pattern, seconds, start=0):
    global seen
    end = time.time() + seconds
    while time.time() < end:
        m = re.search(pattern, clean(seen[start:]))
        if m: return m
        try:
            d = tty.recv(65536)
            if not d: time.sleep(1); break
            seen += d.decode(errors="replace")
        except TimeoutError: pass
    return None
def send(s): tty.sendall(s.encode() + b"\r")
def monitor(cmd, **args):
    if not getattr(monitor, "f", None):
        monitor.f = qmp.makefile("rw"); monitor.f.readline(); monitor("qmp_capabilities")
    monitor.f.write(json.dumps({"execute": cmd, "arguments": args}) + "\n"); monitor.f.flush()
    while True:
        r = json.loads(monitor.f.readline())
        if "return" in r or "error" in r: return r
def press(key): monitor("send-key", keys=[{"type": "qcode", "data": key}]); time.sleep(0.15)
def shot(to): monitor("screendump", filename=f"{out}.ppm"); time.sleep(1); subprocess.run(["convert", f"{out}.ppm", "-resize", "1024x", "-quality", "50", to])
def main():
    t = time.time()
    for mark in (r"psboot: booting ", r"Command line: root=UUID", r"Finished .*[Ss]witch.*[Rr]oot|initrd-switch-root|Switching root"):
        print(f"PROTO-BOOT {mark[:24]!r} {'after %.0f s' % (time.time() - t) if until(mark, 100) else 'not seen'}", flush=True)
    if not until(r"login: ?$", 300): return "no login prompt"
    print(f"PROTO-BOOT login prompt after {time.time() - t:.0f} s", flush=True)
    for _ in range(3):
        at = len(seen)
        send(user)
        if not until(r"(Password|Passwor[td]|Kennwort): ?", 30, at): continue
        time.sleep(0.5); at = len(seen)
        send(password)
        time.sleep(2); send("echo READY-$((6*7))")
        if until(r"READY-42", 30, at): break
    else: return "not logged in"
    print("PROTO-BOOT logged in by the password", flush=True)
    at = first = len(seen)
    # The bundle puts check.sh in /run: without it, on the distribution's own kernel, there is none.
    what = "bash /run/psboot-test.sh " + kind if kind != "own" else \
        'sh -c "echo PROTO-IN uname \\$(uname -r), by \\$SUDO_USER, \\$(systemctl is-system-running --wait), modules \\$(wc -l < /proc/modules), \\$(findmnt -n -o SOURCE,FSTYPE /)"'
    send(f"echo '{password}' | sudo -S {what}; echo END-$((6*7))")
    done = until(r"END-42", 600, at)
    print("\n".join(l for l in clean(seen[at:]).split("\n") if "PROTO-IN" in l), flush=True)
    if kind == "desktop":
        until("(?!)", 25); shot(f"{out}.jpg")
        # By the keys of a German keyboard: "-" is where a US one has "/".
        press("ret"); until("(?!)", 4)
        for c in password: press({"-": "slash"}.get(c, c))
        press("ret"); until("(?!)", 50); shot(f"{out}-session.jpg")
        at = len(seen)
        send("loginctl list-sessions --no-legend | sed 's/^/PROTO-IN session /'; echo END2-$((6*7))")
        until(r"END2-42", 20, at)
        print("\n".join(l for l in clean(seen[at:]).split("\n") if l.startswith("PROTO-IN")), flush=True)
    if not done: return "check.sh did not end"
    if f"uname {want}," not in clean(seen[first:]): return f"not on {want}"
    send(f"echo '{password}' | sudo -S systemctl poweroff")
    until("(?!)", 90)
    if q.poll() is None: return "no poweroff"
why = main()
q.kill()
open(f"{out}.log", "w").write(clean(seen))
text = clean(seen)
print("\n".join(l for l in text.split("\n") if re.search(r"psboot: |Command line:", l))[:3000])
for j in (f"{out}.jpg", f"{out}-session.jpg"):
    if os.path.exists(j): subprocess.run(f"echo BEGIN-JPG {name}{'-session' if 'session' in j else ''}; base64 -w 200 {j}; echo END-JPG", shell=True)
if why:
    print(f"PROTO-BOOT {name} {kind}: FAILED: {why}\n--- the console's end"); print(text[-7000:])
    raise SystemExit(1)
print(f"PROTO-BOOT {name} {kind}: ok")
