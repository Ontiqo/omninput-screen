# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Makes the receiver's WebAssembly load on Samsung TVs from 2021 (Tizen 6.0, Chromium 76) as well as newer ones.

Rust writes `call_indirect` with its table number as a five-byte LEB128 (the reference-types encoding, read by
Chromium 96 and later); the TVs before 2023 read only the one-byte form, a zero. Every table number here is 0, so
this writes each one as that single byte and fixes the function and section sizes. Nothing else changes: branches in
WebAssembly are structured, not byte offsets. It also lists the features the module uses, and fails on any the 2021
engine lacks (SIMD, threads, multi-value blocks, other reference-types instructions).

python wasm-for-older-tvs.py in.wasm out.wasm
"""
import sys

# What Chromium 76 runs: the MVP, mutable globals, sign extension, non-trapping float-to-int and bulk memory.
ALLOWED = {"sign-ext", "nontrapping-fptoint", "bulk-memory"}


def leb(b: bytes, i: int):
    r = s = 0
    while True:
        x = b[i]
        i += 1
        r |= (x & 0x7F) << s
        s += 7
        if x < 0x80:
            return r, i


def enc(n: int) -> bytes:
    out = bytearray()
    while True:
        x = n & 0x7F
        n >>= 7
        if n:
            out.append(x | 0x80)
        else:
            out.append(x)
            return bytes(out)


def body(b: bytes, j: int, end: int, used: set) -> bytes:
    """One function body's instructions (from after its locals), with call_indirect's table index rewritten."""
    out = bytearray()
    while j < end:
        start = j
        op = b[j]
        j += 1
        if op in (0x02, 0x03, 0x04):
            if b[j] in (0x40, 0x7F, 0x7E, 0x7D, 0x7C):
                j += 1
            else:
                used.add("multi-value")
                _, j = leb(b, j)
        elif op in (0x0C, 0x0D, 0x10, 0x20, 0x21, 0x22, 0x23, 0x24, 0x41, 0x42):
            _, j = leb(b, j)
        elif op == 0x0E:
            n, j = leb(b, j)
            for _ in range(n + 1):
                _, j = leb(b, j)
        elif op == 0x11:
            _, j = leb(b, j)
            type_end = j
            table, j = leb(b, j)
            if table != 0:
                raise SystemExit(f"call_indirect on table {table}: needs reference types")
            out += b[start:type_end] + b"\x00"
            continue
        elif 0x28 <= op <= 0x3E:
            _, j = leb(b, j)
            _, j = leb(b, j)
        elif op in (0x3F, 0x40):
            j += 1
        elif op == 0x43:
            j += 4
        elif op == 0x44:
            j += 8
        elif 0xC0 <= op <= 0xC4:
            used.add("sign-ext")
        elif op == 0xFC:
            sub, j = leb(b, j)
            if sub <= 7:
                used.add("nontrapping-fptoint")
            elif sub in (8, 9, 10, 11):
                used.add("bulk-memory")
                if sub == 8:
                    _, j = leb(b, j)
                    j += 1
                elif sub == 9:
                    _, j = leb(b, j)
                elif sub == 10:
                    j += 2
                else:
                    j += 1
            else:
                used.add(f"table instruction 0xFC {sub}")
                raise SystemExit(f"unsupported instruction 0xFC {sub}")
        elif op in (0x1C, 0x25, 0x26, 0xD0, 0xD1, 0xD2) or op >= 0xFD:
            raise SystemExit(f"instruction 0x{op:02X} needs a newer engine than a 2021 TV's")
        out += b[start:j]
    return bytes(out)


def main() -> None:
    src, dst = sys.argv[1], sys.argv[2]
    b = open(src, "rb").read()
    out = bytearray(b[:8])
    used: set = set()
    i = 8
    while i < len(b):
        sid = b[i]
        size, j = leb(b, i + 1)
        end = j + size
        if sid != 10:
            out += b[i:end]
            i = end
            continue
        n, j = leb(b, j)
        section = bytearray(enc(n))
        for _ in range(n):
            bs, j = leb(b, j)
            be = j + bs
            locals_start = j
            nl, j = leb(b, j)
            for _ in range(nl):
                _, j = leb(b, j)
                j += 1
            fn = b[locals_start:j] + body(b, j, be, used)
            section += enc(len(fn)) + fn
            j = be
        out += bytes([10]) + enc(len(section)) + section
        i = end
    extra = used - ALLOWED
    if extra:
        raise SystemExit(f"features a 2021 TV lacks: {sorted(extra)}")
    open(dst, "wb").write(out)
    print(f"{dst}: {len(b)} -> {len(out)} bytes; features: {', '.join(sorted(used)) or 'MVP only'}")


if __name__ == "__main__":
    main()
