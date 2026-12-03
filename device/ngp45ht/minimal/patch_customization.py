#!/usr/bin/env python3
"""patch_customization.py —— 让首启的 KernelSU 管理器安装变成「已装就跳过」

镜像里 /system/bin/customization.sh 在 ro.rg52.root=kernelsu 时会执行
    pm install /system/etc/KernelSUNext.apk
本仓库把管理器做成了 system app（/system/app/KernelSUNext/），此时包已存在，
`pm install`（非 -r）会报 INSTALL_FAILED_ALREADY_EXISTS，只留一行噪音。这里加个门控。

用法：patch_customization.py <原文件> <输出文件>
"""
import difflib
import subprocess
import sys

OLD = 'pm install /system/etc/KernelSUNext.apk'
NEW = 'pm path com.rifsxd.ksunext >/dev/null 2>&1 || \\\n            pm install /system/etc/KernelSUNext.apk'


def main(src, dst):
    text = open(src, encoding='utf-8').read()
    if text.count(OLD) != 1:
        print('FAIL: 锚点 %r 出现 %d 次（期望 1）' % (OLD, text.count(OLD)))
        return 1
    out = text.replace(OLD, NEW)
    open(dst, 'w', encoding='utf-8', newline='\n').write(out)
    r = subprocess.run(['sh', '-n', dst], capture_output=True, text=True)
    if r.returncode != 0:
        print('FAIL sh -n: %s' % r.stderr.strip())
        return 1
    d = [l for l in difflib.unified_diff(text.splitlines(), out.splitlines(), lineterm='', n=0)
         if l.startswith(('+', '-')) and not l.startswith(('+++', '---'))]
    print('  patch_customization: %d 行变更，sh -n OK' % len(d))
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
