#!/usr/bin/env python3
"""e2surgery.py —— 对 ext4 分区镜像做离线增删（只依赖 e2fsprogs 的 debugfs）

用法（IMG 可以是 p4.img 这类已抽出的分区镜像，也可以写 "xxx.img?offset=N"）:

  getxattr IMG PATH                     打印 PATH 的 security.selinux 值（hex）
  delpath  IMG PATH [PATH...]           递归删除（目录/文件均可，不存在则跳过）
  put      IMG SRC DST MODE [UID GID]   写入文件并设 mode/uid/gid
             [--xattr-hex HEX]          显式指定 security.selinux 值
             [--xattr-from PATH]        从镜像里另一个文件继承 security.selinux
  md5      IMG PATH                     打印镜像内文件的 md5
  stats    IMG                          打印 Block count / Free blocks

设计约束：debugfs 的所有命令都通过 subprocess 调，退出码不可靠（多数失败只打
"File not found" 到 stderr 但返回 0），所以每个断言都靠"操作后重新 ls/stat"判定。
"""
import hashlib
import os
import re
import subprocess
import sys
import tempfile


def dbg(img, cmd, write=False):
    args = ['debugfs'] + (['-w'] if write else []) + ['-R', cmd, img]
    r = subprocess.run(args, capture_output=True, text=True, errors='replace')
    return (r.stdout or '') + (r.stderr or '')


def is_dir_mode(mode):
    """debugfs 的 mode 是 '040755' / '0100644' 这种七位八进制。"""
    try:
        return int(mode, 8) & 0o170000 == 0o040000
    except ValueError:
        return False


def ls_p(img, path):
    """返回 [(name, mode_octal_str, size)]，解析 debugfs 'ls -p'。"""
    out = dbg(img, 'ls -p %s' % path)
    ents = []
    for line in out.splitlines():
        line = line.strip()
        if not line.startswith('/'):
            continue
        f = line.split('/')
        # /<ino>/<mode>/<uid>/<gid>/<name>/...
        if len(f) < 6:
            continue
        name, mode = f[5], f[2]
        if name in ('', '.', '..'):
            continue
        # 'ls -p' 的第 7 个字段就是文件大小（目录恒为 0）
        try:
            size = int(f[6])
        except (IndexError, ValueError):
            size = 0
        ents.append((name, mode, size))
    return ents


def lookup(img, path):
    path = path.rstrip('/')
    parent, name = os.path.split(path)
    parent = parent or '/'
    for n, mode, size in ls_p(img, parent):
        if n == name:
            return mode, size
    return None, 0


def delpath(img, path, report=print, depth=0):
    path = path.rstrip('/')
    pad = '  ' * (depth + 1)
    mode, size = lookup(img, path)
    if mode is None:
        report('%sskip (absent) %s' % (pad, path))
        return 0
    freed = 0
    if is_dir_mode(mode):
        for n, m, s in ls_p(img, path):
            freed += delpath(img, '%s/%s' % (path, n), report, depth + 1)
        dbg(img, 'rmdir %s' % path, write=True)
        report('%srmdir %s' % (pad, path))
    else:
        dbg(img, 'rm %s' % path, write=True)
        report('%srm    %s  (%s B)' % (pad, path, size))
        freed = size
    return freed


def get_selinux(img, path):
    out = dbg(img, 'ea_list %s' % path.rstrip('/'))
    m = re.search(r'security\.selinux[^\n]*?"([^"]*)"', out)
    if not m:
        return None
    raw = m.group(1)
    # debugfs 把不可打印字节打成 \ooo
    val = re.sub(r'\\([0-7]{3})', lambda z: chr(int(z.group(1), 8)), raw)
    return val.encode('latin-1')


def set_selinux(img, path, value):
    if value is None:
        return False
    if not value.endswith(b'\x00'):
        value += b'\x00'
    with tempfile.NamedTemporaryFile(delete=False) as vf:
        vf.write(value)
        vp = vf.name
    cmds = [
        'ea_rm %s security.selinux' % path,
        'ea_set -f %s %s security.selinux' % (vp, path),
    ]
    with tempfile.NamedTemporaryFile('w', delete=False) as cf:
        cf.write('\n'.join(cmds) + '\n')
        cp = cf.name
    try:
        dbg(img, 'unlink /dev/null')  # 预热，忽略
        r = subprocess.run(['debugfs', '-w', '-f', cp, img],
                           capture_output=True, text=True, errors='replace')
        return 'ea_set' not in (r.stderr or '')
    finally:
        os.unlink(vp)
        os.unlink(cp)


def ensure_dirs(img, path):
    """逐级创建目录（debugfs 的 mkdir 不建父目录）。"""
    parts = [p for p in path.strip('/').split('/') if p]
    cur = ''
    for p in parts:
        cur = cur + '/' + p
        if lookup(img, cur)[0] is None:
            dbg(img, 'mkdir %s' % cur, write=True)


def put(img, src, dst, mode, uid, gid, xattr_hex=None, xattr_from=None):
    dst = dst.rstrip('/')
    parent = os.path.dirname(dst)
    if lookup(img, parent)[0] is None:
        ensure_dirs(img, parent)
    val = None
    if xattr_hex:
        val = bytes.fromhex(xattr_hex)
    elif xattr_from:
        val = get_selinux(img, xattr_from)
    old, _ = lookup(img, dst)
    if old is not None:
        dbg(img, 'rm %s' % dst, write=True)
    dbg(img, 'write %s %s' % (src, dst), write=True)
    dbg(img, 'sif %s mode %s' % (dst, mode), write=True)
    dbg(img, 'sif %s uid %s' % (dst, uid), write=True)
    dbg(img, 'sif %s gid %s' % (dst, gid), write=True)
    if val is not None:
        set_selinux(img, dst, val)
    # 断言
    cur, size = lookup(img, dst)
    want = os.path.getsize(src)
    ok = cur is not None and int(cur, 8) & 0o7777 == int(mode, 8) & 0o7777 and size == want
    label = get_selinux(img, dst)
    return ok, size, want, label


def md5_in_img(img, path):
    with tempfile.NamedTemporaryFile(delete=False) as tf:
        tp = tf.name
    try:
        dbg(img, 'dump %s %s' % (path, tp))
        if not os.path.exists(tp):
            return None
        h = hashlib.md5()
        with open(tp, 'rb') as f:
            for chunk in iter(lambda: f.read(1 << 20), b''):
                h.update(chunk)
        return h.hexdigest()
    finally:
        if os.path.exists(tp):
            os.unlink(tp)


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    cmd, img = argv[1], argv[2]
    if cmd == 'getxattr':
        v = get_selinux(img, argv[3])
        print(v.hex() if v else '')
        return 0
    if cmd == 'delpath':
        total = 0
        for p in argv[3:]:
            total += delpath(img, p, print)
        print('  freed: %.1f MiB' % (total / 1048576.0))
        return 0
    if cmd == 'put':
        src, dst, mode = argv[3], argv[4], argv[5]
        uid = argv[6] if len(argv) > 6 and not argv[6].startswith('-') else '0'
        gid = argv[7] if len(argv) > 7 and not argv[7].startswith('-') else '0'
        xh = xf = None
        if '--xattr-hex' in argv:
            xh = argv[argv.index('--xattr-hex') + 1]
        if '--xattr-from' in argv:
            xf = argv[argv.index('--xattr-from') + 1]
        ok, size, want, label = put(img, src, dst, mode, uid, gid, xh, xf)
        print('  put %-46s size=%s/%s mode=%s label=%s %s' % (
            dst, size, want, mode,
            (label or b'').decode('latin-1', 'replace') or 'NONE',
            'OK' if ok else 'FAIL'))
        return 0 if ok else 1
    if cmd == 'dump':
        out = dbg(img, 'dump %s %s' % (argv[3], argv[4]))
        ok = os.path.exists(argv[4]) and os.path.getsize(argv[4]) > 0
        print(('  dump %s -> %s (%d B)' % (argv[3], argv[4], os.path.getsize(argv[4])))
              if ok else '  dump %s -> MISSING' % argv[3])
        return 0 if ok else 1
    if cmd == 'exists':
        mode, size = lookup(img, argv[3])
        print('YES %s (%s)' % (argv[3], mode) if mode else 'NO  %s' % argv[3])
        return 0 if mode else 1
    if cmd == 'md5':
        m = md5_in_img(img, argv[3])
        print(m or 'MISSING')
        return 0 if m else 1
    if cmd == 'stats':
        out = dbg(img, 'stats')
        for line in out.splitlines():
            if re.search(r'(Block count|Free blocks|Free inodes|Filesystem state)', line):
                print('  ' + line.strip())
        return 0
    print('unknown cmd: %s' % cmd)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
