#!/usr/bin/env python3
"""Read-only scan of TaleWorlds.Native.dll for immediate capacity constants and direct xrefs.

Usage: python scan_const_refs.py <TaleWorlds.Native.dll> [out.json]
No file in the game directory is modified.
"""
import json
import struct
import sys
from pathlib import Path


def sections(data):
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    n = struct.unpack_from("<H", data, pe + 6)[0]
    opt_size = struct.unpack_from("<H", data, pe + 20)[0]
    opt = pe + 24
    base = struct.unpack_from("<Q", data, opt + 24)[0]
    sec = opt + opt_size
    out = []
    for i in range(n):
        o = sec + i * 40
        name = data[o:o + 8].rstrip(b"\0").decode("ascii", "replace")
        vsize, va, rsize, rptr = struct.unpack_from("<IIII", data, o + 8)
        out.append({"name": name, "rva": va, "vsize": vsize, "raw": rptr, "rsize": rsize})
    return base, out


def main():
    dll = Path(sys.argv[1])
    data = dll.read_bytes()
    base, secs = sections(data)
    text = next(s for s in secs if s["name"] == ".text")
    rd = data[text["raw"]:text["raw"] + text["rsize"]]
    result = {"image_base": hex(base), "size": hex(len(data)), "sections": secs, "constant_hits": {}, "direct_calls_to_getter": [], "rip_refs_to_getter": []}
    for value in (0x7f8, 0x7f9, 0x7ff, 0x800, 0x1000, 0x330, 0xaa0):
        needle = struct.pack("<I", value)
        hits = []
        start = 0
        while True:
            i = rd.find(needle, start)
            if i < 0:
                break
            rva = text["rva"] + i
            lo = max(0, i - 12)
            hi = min(len(rd), i + 20)
            hits.append({"rva": hex(rva), "context_hex": rd[lo:hi].hex(" ")})
            start = i + 1
        result["constant_hits"][hex(value)] = {"count": len(hits), "hits": hits}
    getter_rva = 0x6f93b0
    for i in range(len(rd) - 5):
        if rd[i] in (0xE8, 0xE9):
            rel = struct.unpack_from("<i", rd, i + 1)[0]
            rva = text["rva"] + i
            if rva + 5 + rel == getter_rva:
                result["direct_calls_to_getter"].append({"rva": hex(rva), "opcode": hex(rd[i])})
    # RIP-relative LEA/MOV forms: 48/4C 8d /r (modrm mod=00 rm=101) or 48/4c 8b /r, disp32.
    for i in range(len(rd) - 7):
        if rd[i] in (0x48, 0x4C) and rd[i + 1] in (0x8D, 0x8B):
            modrm = rd[i + 2]
            if (modrm & 0xC7) == 0x05:
                disp = struct.unpack_from("<i", rd, i + 3)[0]
                rva = text["rva"] + i
                if rva + 7 + disp == getter_rva:
                    result["rip_refs_to_getter"].append({"rva": hex(rva), "bytes": rd[i:i + 7].hex(" ")})
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    txt = json.dumps(result, indent=1)
    if out:
        out.write_text(txt, encoding="utf-8")
    for val, item in result["constant_hits"].items():
        print(val, item["count"])
        for h in item["hits"][:40]:
            print(" ", h["rva"], h["context_hex"])
    print("direct calls to getter", result["direct_calls_to_getter"])
    print("rip refs to getter", result["rip_refs_to_getter"])


if __name__ == "__main__":
    main()
