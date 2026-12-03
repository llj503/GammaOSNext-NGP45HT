#!/usr/bin/env python3
"""zero_free.py —— 把 ext4 镜像里「已释放」的数据块清零

为什么需要：ext4 删文件只清位图，块里的旧字节还留在镜像里。于是
  · 交付的 .img.xz 压不小（删掉的 1.1 GB apk/zst 本身已是压缩数据，仍占压缩流）；
  · 删掉的付费 APK（DraStic）理论上还能从镜像里刨出来。
空闲块清零后再 xz，体积才会真的掉下来。

用法：zero_free.py <img 或 "img?offset=N">

安全性：只清「块位图标记为空闲」的块；超级块、GDT、位图、inode 表都在用，不会碰。
清零后调用方仍需 e2fsck -fn 复核 + dump 文件比对 md5。
"""
import struct
import sys

ZERO = b'\0' * (1 << 20)


def parse_target(arg):
    if '?offset=' in arg:
        p, off = arg.split('?offset=', 1)
        return p, int(off)
    return arg, 0


def read_exact(f, off, n):
    f.seek(off)
    b = f.read(n)
    if len(b) != n:
        raise IOError('short read at %d' % off)
    return b


def flush(f, base, bs, start, end):
    total = (end - start) * bs
    f.seek(base + start * bs)
    while total:
        n = min(len(ZERO), total)
        f.write(ZERO[:n])
        total -= n
    return end - start


def main(arg):
    path, base = parse_target(arg)
    f = open(path, 'r+b')
    sb = read_exact(f, base + 1024, 1024)
    if struct.unpack_from('<H', sb, 56)[0] != 0xEF53:
        print('  不是 ext2/3/4 超级块: %s' % path)
        return 1
    blocks_lo = struct.unpack_from('<I', sb, 4)[0]
    first_data = struct.unpack_from('<I', sb, 20)[0]
    log_bs = struct.unpack_from('<I', sb, 24)[0]
    bpg = struct.unpack_from('<I', sb, 32)[0]
    incompat = struct.unpack_from('<I', sb, 96)[0]
    desc_size = struct.unpack_from('<H', sb, 254)[0]

    bs = 1024 << log_bs
    is64 = bool(incompat & 0x80)
    if is64 and desc_size < 64:
        desc_size = 64
    if desc_size < 32:
        desc_size = 32
    groups = (blocks_lo + bpg - 1) // bpg
    gdt_off = base + (first_data + 1) * bs

    freed = zeroed = 0
    for g in range(groups):
        desc = read_exact(f, gdt_off + g * desc_size, desc_size)
        bm = struct.unpack_from('<I', desc, 0)[0]
        if is64:
            bm |= struct.unpack_from('<I', desc, 0x20)[0] << 32
        bitmap = read_exact(f, base + bm * bs, bs)
        gstart = first_data + g * bpg
        run = None
        for i in range(bpg):
            blk = gstart + i
            if blk >= blocks_lo:
                break
            used = (bitmap[i >> 3] >> (i & 7)) & 1
            if not used:
                freed += 1
                if run is None:
                    run = blk
            elif run is not None:
                zeroed += flush(f, base, bs, run, blk)
                run = None
        if run is not None:
            zeroed += flush(f, base, bs, run, min(gstart + bpg, blocks_lo))

    f.close()
    print('  空闲 %d 块（%.1f MiB），清零 %d 块（%.1f MiB）'
          % (freed, freed * bs / 1048576.0, zeroed, zeroed * bs / 1048576.0))
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
