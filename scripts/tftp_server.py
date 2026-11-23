#!/usr/bin/env python3
"""Minimal TFTP server: RRQ (read) + WRQ (upload for U-Boot tftpput).
Lenient WRQ state machine: accept whatever block the client sends, ACK it,
append sequentially (handles lost first block / OACK race).
"""
import os, socket, struct, sys

OP_RRQ, OP_WRQ, OP_DATA, OP_ACK, OP_ERROR, OP_OACK = 1, 2, 3, 4, 5, 6
DEF_BLKSIZE = 512

def log(*a):
    print(*a, flush=True)

def parse_opts(parts):
    opts = {}
    for i in range(0, len(parts) - 1, 2):
        k = parts[i].decode(errors="replace").lower()
        if not k:
            break
        v = parts[i+1].decode(errors="replace") if i+1 < len(parts) else ""
        if v:
            opts[k] = v
    return opts

def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "."
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 69
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("0.0.0.0", port))
    log(f"[tftp] listening 0.0.0.0:{port} root={root}")
    while True:
        try:
            data, addr = s.recvfrom(8192)
        except Exception as e:
            log("[tftp] recv err", e); continue
        if len(data) < 4:
            continue
        op = struct.unpack("!H", data[:2])[0]

        if op == OP_WRQ:
            parts = data[2:].split(b"\x00")
            fname = parts[0].decode(errors="replace")
            opts = parse_opts(parts[2:])
            log(f"[tftp] WRQ from {addr} file={fname} opts={opts}")
            ts = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            ts.bind(("0.0.0.0", 0))
            ts.settimeout(3)
            blksize = int(opts.get("blksize", DEF_BLKSIZE))
            if opts:
                oack = struct.pack("!H", OP_OACK)
                for k, v in opts.items():
                    if k == "blksize":
                        v = str(blksize)
                    oack += k.encode() + b"\x00" + str(v).encode() + b"\x00"
                ts.sendto(oack, addr)
                log(f"[tftp] WRQ OACK blksize={blksize}")
            else:
                ts.sendto(struct.pack("!HH", OP_ACK, 0), addr)
                log("[tftp] WRQ ACK0")
            outpath = os.path.join(root, os.path.basename(fname))
            total = 0
            last_ack = 0
            first_data = True
            with open(outpath, "wb") as f:
                while True:
                    try:
                        pkt, src = ts.recvfrom(blksize + 8)
                    except socket.timeout:
                        log(f"[tftp] WRQ timeout total={total}"); break
                    wop = struct.unpack("!H", pkt[:2])[0]
                    if wop == OP_ERROR:
                        log(f"[tftp] WRQ ERROR: {pkt[4:]}"); break
                    if wop != OP_DATA:
                        continue
                    blk = struct.unpack("!H", pkt[2:4])[0]
                    payload = pkt[4:]
                    if first_data:
                        log(f"[tftp] first DATA blk={blk} len={len(payload)}")
                        if blk != 1:
                            log(f"[tftp] NOTE first block is {blk} (blk1 lost or OACK race)")
                        first_data = False
                    if blk == ((last_ack + 1) & 0xFFFF):
                        f.write(payload)
                        total += len(payload)
                        last_ack = blk
                        ts.sendto(struct.pack("!HH", OP_ACK, blk), addr)
                        if len(payload) < blksize:
                            log(f"[tftp] WRQ done {fname} size={total}"); break
                    else:
                        # duplicate or out-of-order: re-ack last
                        ts.sendto(struct.pack("!HH", OP_ACK, last_ack), addr)
            ts.close()
            continue

        if op != OP_RRQ:
            continue

        parts = data[2:].split(b"\x00")
        fname = parts[0].decode(errors="replace")
        opts = parse_opts(parts[2:])
        log(f"[tftp] RRQ from {addr} file={fname} opts={opts}")
        path = os.path.join(root, fname)
        if not os.path.isfile(path):
            s.sendto(struct.pack("!HH", OP_ERROR, 1) + b"File not found\x00", addr)
            continue
        ts = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        ts.bind(("0.0.0.0", 0))
        ts.settimeout(5)
        with open(path, "rb") as f:
            blob = f.read()
        blksize = int(opts.get("blksize", DEF_BLKSIZE))
        if opts:
            oack = struct.pack("!H", OP_OACK)
            for k, v in opts.items():
                if k == "blksize":
                    v = str(blksize)
                oack += k.encode() + b"\x00" + str(v).encode() + b"\x00"
            ts.sendto(oack, addr)
            try: ts.recvfrom(1024)
            except socket.timeout: pass
        total = len(blob)
        nblk = (total + blksize - 1) // blksize or 1
        log(f"[tftp] sending {fname}: {total}B / {nblk} blk (bs={blksize})")
        ok = True
        for i in range(nblk):
            chunk = blob[i*blksize:(i+1)*blksize]
            blk = (i + 1) & 0xFFFF
            pkt = struct.pack("!HH", OP_DATA, blk) + chunk
            retries = 0
            while True:
                ts.sendto(pkt, addr)
                try:
                    ack, _ = ts.recvfrom(1024)
                    ablk = struct.unpack("!H", ack[2:4])[0]
                    if struct.unpack("!H", ack[:2])[0] == OP_ACK and ablk == blk:
                        break
                except socket.timeout:
                    retries += 1
                    if retries > 6:
                        log(f"[tftp] timeout blk {blk}"); ok = False; break
            if not ok: break
            if len(chunk) < blksize: break
        ts.close()
        log(f"[tftp] done {fname} ok={ok}")

if __name__ == "__main__":
    main()
