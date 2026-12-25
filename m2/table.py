"""table.py old <image>: the table ps5-install makes today, after PS5 OS's 32 MiB, with LBAs of the whole disk."""
import binascii, os, struct, sys, uuid
image = sys.argv[2]
S, START, TAIL = 512, 65536, 34224
last = os.path.getsize(image) // S - 1 - TAIL
root, esp = uuid.UUID("4f68bce3-e8cd-4db1-96e7-fbcaf984b709"), uuid.UUID("c12a7328-f81f-11d2-ba4b-00a0c93ec93b")
def entry(kind, a, b, name): return struct.pack("<16s16sQQQ72s", kind.bytes_le, uuid.uuid4().bytes_le, a, b, 0, name.encode("utf-16le"))
e = (entry(root, 67584, 2099199, "ps5root-m2") + entry(esp, 2099200, 3147775, "ps5esp-m2")).ljust(32 * 128, b"\0")
guid = uuid.uuid4().bytes_le
def header(me, other, at):
    h = struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, me, other, START + 10, last - 9, guid, at, 32, 128, binascii.crc32(e))
    return (h[:16] + struct.pack("<I", binascii.crc32(h)) + h[20:]).ljust(S, b"\0")
mbr = b"\0" * 446 + struct.pack("<B3sB3sII", 0, b"\0\2\0", 0xEE, b"\xff" * 3, START + 1, 0xFFFFFFFF) + b"\0" * 48 + b"\x55\xaa"
with open(image, "r+b") as f:
    f.seek(START * S); f.write(mbr + header(START + 1, last, START + 2) + e)
    f.seek((last - 8) * S); f.write(e + header(last, START + 1, last - 8))
