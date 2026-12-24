#!/usr/bin/env python3
"""What a cgroup holds in memory that is not page cache, and what a tmpfs holds, each at its most."""
import os, sys, time
cg, tmpfs, stop = sys.argv[1:4]
KEYS = ("anon", "shmem", "slab_unreclaimable", "kernel_stack", "pagetables", "percpu")
def used():
    s = os.statvfs(tmpfs)
    return (s.f_blocks - s.f_bfree) * s.f_frsize
at0 = used()
best, parts, disk, anon = 0, {}, 0, 0
while not os.path.exists(stop):
    try:
        with open(f"{cg}/memory.stat") as f:
            d = dict(l.split() for l in f)
        d = {k: int(d.get(k, 0)) for k in KEYS}
        if sum(d.values()) > best:
            best, parts = sum(d.values()), d
        anon = max(anon, d["anon"])
    except OSError:
        pass
    disk = max(disk, used() - at0)
    time.sleep(0.2)
m = lambda b: f"{b / 1048576:.0f}"
print(f"PROTO memory peak {m(best)} MiB ({', '.join(f'{k} {m(v)}' for k, v in parts.items())}); anon alone {m(anon)};"
      f" runtime {m(at0)} MiB in RAM, grew by {m(disk)}", flush=True)
