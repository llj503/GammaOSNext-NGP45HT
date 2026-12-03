#!/usr/bin/env python3
"""cmp_roots.py —— 对两个镜像的指定目录做逐文件 md5 比对（找隐藏的数据损坏）

用法：cmp_roots.py <imgA?offset=N> <imgB?offset=N> <min_size_bytes> <root...>
"""
import hashlib
import os
import subprocess
import sys
import tempfile

def dbg(img, cmd):
    r = subprocess.run(['debugfs', '-R', cmd, img], capture_output=True, text=True, errors='replace')
    return (r.stdout or '') + (r.stderr or '')

def ls(img, path):
    out = dbg(img, 'ls -p %s' % path)
    ents = []
    for line in out.splitlines():
        line = line.strip()
        if not line.startswith('/'):
            continue
        f = line.split('/')
        if len(f) < 7:
            continue
        name, mode, size = f[5], f[2], f[6]
        if name in ('', '.', '..'):
            continue
        try:
            size = int(size)
        except ValueError:
            size = 0
        ents.append((name, int(mode, 8), size))
    return ents

def walk(img, root, acc):
    for name, mode, size in ls(img, root):
        p = root.rstrip('/') + '/' + name
        if mode & 0o170000 == 0o040000:
            walk(img, p, acc)
        else:
            acc[p] = size

def md5(img, path, _tmp=None):
    """用 debugfs cat 直接走管道算 md5，不落临时文件（避开 safe-delete shim 的批量确认）。"""
    r = subprocess.run(['debugfs', '-R', 'cat %s' % path, img], capture_output=True)
    data = r.stdout
    if not data:
        return None
    return hashlib.md5(data).hexdigest()

def main():
    a, b, min_size = sys.argv[1], sys.argv[2], int(sys.argv[3])
    roots = sys.argv[4:]
    fa, fb = {}, {}
    for r in roots:
        walk(a, r, fa)
        walk(b, r, fb)
    common = [p for p in fb if p in fa and fa[p] == fb[p] and fb[p] >= min_size]
    print('交集文件(≥%dKB): %d / A=%d B=%d' % (min_size // 1024, len(common), len(fa), len(fb)))
    bad = 0
    for i, p in enumerate(common, 1):
        ha, hb = md5(a, p), md5(b, p)
        if ha != hb:
            bad += 1
            print('  DIFF %s  %s != %s' % (p, ha, hb), flush=True)
        if i % 500 == 0:
            print('  ...%d/%d' % (i, len(common)), flush=True)
    print('比对完成，差异 %d 个' % bad)
    return 1 if bad else 0

sys.exit(main())
