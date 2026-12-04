#!/usr/bin/env python3
"""patch_customization.py —— customization.sh 两处改动

1) 首启闸门修正：原条件是
       [ ! -d /data/setupcompleted ] && [ -z $(getprop persist.sys.device_provisioned) ]
   `-d` 用在文件标记上恒真，而 persist.sys.device_provisioned 这台机器根本不设，
   于是这段**每次开机都跑** → 玩家卸载 KernelSU-Next 管理器后重启会被 `pm install` 装回来。
   改为再加一次性 marker /data/ngp/customization-done，并在段尾写它。

2) KernelSU 管理器安装加 `pm path ... ||` 门控，避免已装时刷 INSTALL_FAILED_ALREADY_EXISTS。

用法：patch_customization.py <原文件> <输出文件>
"""
import difflib
import subprocess
import sys

OLD_COND = 'if [ ! -d /data/setupcompleted ] && [ -z $(getprop persist.sys.device_provisioned) ]; then'
NEW_COND = ('if [ ! -d /data/setupcompleted ] && [ -z "$(getprop persist.sys.device_provisioned)" ] \\\n'
            '   && [ ! -e /data/system/customization-done ]; then')

OLD_INS = 'pm install /system/etc/KernelSUNext.apk'
NEW_INS = ('pm path com.rifsxd.ksunext >/dev/null 2>&1 || \\\n'
           '            pm install /system/etc/KernelSUNext.apk')

# 注意：本服务以 system uid 运行（init.rc: user system / group system），
# 而 /data/ngp 是 root:root 0700 —— 往那里写会触发 redirection error，
# 非交互 sh 直接退出（实测 exit status 1、marker 没写成）。改成 system 可写的路径。
MARKER = ('    # 一次性标记：本段只跑首启一次，之后玩家卸载内置应用不会被装回来\n'
          '    touch /data/system/customization-done 2>/dev/null')


def main(src, dst):
    text = open(src, encoding='utf-8').read()

    if text.count(OLD_COND) != 1:
        print('FAIL: 首启闸门锚点出现 %d 次（期望 1）' % text.count(OLD_COND))
        return 1
    text = text.replace(OLD_COND, NEW_COND)

    if text.count(OLD_INS) != 1:
        print('FAIL: KernelSU 安装锚点出现 %d 次（期望 1）' % text.count(OLD_INS))
        return 1
    text = text.replace(OLD_INS, NEW_INS)

    lines = text.split('\n')
    for i in range(len(lines) - 1, -1, -1):
        if lines[i].rstrip() == 'fi':
            lines.insert(i, MARKER)
            break
    else:
        print('FAIL: 找不到顶层 fi')
        return 1
    out = '\n'.join(lines)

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
