#!/usr/bin/env python3
"""patch_fixup.py —— 给「镜像内自带的那份」ngp-fixup.sh 打极简补丁

不替换成仓库 HEAD 的版本：仓库文件（59497 B）与 v43r4 镜像里的文件（58213 B,
md5 2e1c424f7ea1cf61c10f28b8f9733e36）不同步，直接覆盖等于把 v43r4 之后的
未知改动一起回退。这里只做三处文本变换，其余字节原样保留。

用法：
  patch_fixup.py <原文件> <输出文件>
退出码 0 = 三处全部命中且 sh -n 通过；1 = 有锚点没找到（镜像版本变了）。
"""
import difflib
import re
import subprocess
import sys

MINIMAL_BLOCK = '''
# ---------------------------------------------------------------------------
# v44-minimal（极简版）：镜像不内置任何模拟器，模拟器由玩家自行安装。
#   判据双路，任一成立即极简：
#     · /vendor/etc/ngp/minimal 标记存在（镜像手术路径写入，删掉即回滚行为）
#     · /vendor/etc/ngp/emulators 目录不存在（源码构建路径不打这个包）
#   没有这两条时行为与原版完全一致，可安全合回主线。
# ---------------------------------------------------------------------------
MINIMAL=0
if [ -e /vendor/etc/ngp/minimal ] || [ ! -d /vendor/etc/ngp/emulators ]; then
    MINIMAL=1
fi
'''




WIFI_ON_BLOCK = """
# ⓪a-2 极简镜像在**向导完成后**默认打开 Wi-Fi：没预置任何模拟器，Aurora Store 是玩家唯一的
# 安装入口。只做一次（marker），之后玩家自己关掉不会被强行打开。
# 注意：必须等向导跑完（/data/setupcompleted）再开 Wi-Fi。开机就开的话，向导的"网络"
# 页会立刻检测到已连接并自动跳到下一步，玩家来不及看清/操作。向导结束后再开，体验等价。
if [ ! -e /data/ngp/wifi-default-on ] && [ -e /data/setupcompleted ]; then
    mkdir -p /data/ngp 2>/dev/null
    if svc wifi enable 2>/dev/null; then
        log -t $TAG "wifi: enabled after setup wizard (first boot)"
        : > /data/ngp/wifi-default-on 2>/dev/null
    fi
fi
"""


def patch_ime(text):
    """T4：手柄拼音（com.llj.ngpime）从镜像移除后，输入法与无障碍引用要跟着收拾"""
    # 1) enabled_input_methods 不再包含 ngpime
    old_list = '"$NGP_IME:$AOSP_IME:$LEANKEY_IME"'
    if old_list not in text:
        return None, 'T4a: 找不到 enabled_input_methods 锚点'
    text = text.replace(old_list, '"$AOSP_IME:$LEANKEY_IME"')

    # 2) 去掉 ime enable $NGP_IME（包已不存在，留着只会刷错误日志）
    old_en = 'ime enable $NGP_IME >/dev/null 2>&1\n'
    if old_en not in text:
        return None, 'T4b: 找不到 ime enable $NGP_IME 行'
    text = text.replace(old_en, '')

    # 3) 无障碍按键过滤服务属于同一个包，包没了就别再写进 enabled_accessibility_services
    a11y_start = 'A11Y=com.llj.ngpime/com.llj.ngpime.NgpKeyFilterService'
    a11y_end = 'log -t $TAG "a11y -> '
    if a11y_start not in text or a11y_end not in text:
        return None, 'T4c: 找不到无障碍服务块'
    i = text.index(a11y_start)
    j = text.index('\n', text.index(a11y_end, i)) + 1
    block = text[i:j]
    guarded = ('# v44-minimal：手柄拼音已从镜像移除，它的无障碍按键过滤服务一并跳过\n'
               'if pm path com.llj.ngpime >/dev/null 2>&1; then\n'
               + ''.join('    ' + l + '\n' for l in block.rstrip('\n').split('\n'))
               + 'fi\n')
    text = text[:i] + guarded + text[j:]
    return text, None


def patch_provisioned(text):
    """首启安装只做一次：用 /data/ngp/provisioned 做「永不复装」闸门。"""
    edits = []

    # 1) 两处 setup.sh 运行条件都加 provisioned 守卫
    conds = (
        'if [ -x /system/bin/setup.sh ] && [ ! -e /data/setupcompleted ]; then',
        'if [ "$_WIZARD_ACTIVE" = 0 ] && [ -x /system/bin/setup.sh ] && [ ! -e /data/setupcompleted ]; then',
    )
    for anchor in conds:
        if text.count(anchor) != 1:
            return None, 'T5a: 运行条件锚点 %d 次：%s' % (text.count(anchor), anchor[:50])
        text = text.replace(
            anchor,
            anchor.replace('; then', ' \\\n   && [ ! -e /data/ngp/provisioned ]; then'))
    edits.append('cond x2')

    # 2) 两处删标记：首启失败重试时仍要能删，provisioned 之后永不删
    old_rm = '[ -e /data/setupcompleted ] && rm -rf /data/setupcompleted 2>/dev/null'
    if text.count(old_rm) != 2:
        return None, 'T5b: rm 锚点 %d 次（期望 2）' % text.count(old_rm)
    text = text.replace(
        old_rm,
        '[ -e /data/setupcompleted ] && [ ! -e /data/ngp/provisioned ] \\\n'
        '        && rm -rf /data/setupcompleted 2>/dev/null')
    edits.append('rm x2')

    # 3) 两处「安装成功」分支写 provisioned
    ok1 = '        echo "OK: 7/7 apps installed" >> "$_PLOG" 2>/dev/null'
    ok2 = '        echo "OK: 7/7 apps installed" >> "$_STATUS" 2>/dev/null'
    if ok1 not in text or ok2 not in text:
        return None, 'T5c: OK 分支锚点缺失'
    touch = '\n        mkdir -p /data/ngp 2>/dev/null; touch /data/ngp/provisioned 2>/dev/null'
    text = text.replace(ok1, ok1 + touch).replace(ok2, ok2 + touch)
    edits.append('ok x2')

    # 4) 已完成首启的机器：把 init 触发器归零，别再拉 gammaossetupwizard
    old_obs = ('    # 已完成首启的机器只做观测，不干预：用户主动卸载 app 不该被强制装回来。\n'
               '    _AFTER=$(_setup_missing)')
    if old_obs not in text:
        return None, 'T5d: 观测分支锚点缺失'
    text = text.replace(old_obs,
                        '    # 已完成首启的机器只做观测，不干预：用户主动卸载 app 不该被强制装回来。\n'
                        '    # 顺手把 init 的触发器归零，避免每次 boot_completed 再拉 gammaossetupwizard。\n'
                        '    setprop persist.gammaos.setupwizard_run 0 2>/dev/null\n'
                        '    _AFTER=$(_setup_missing)')
    edits.append('prop')
    print('    T5: ' + ', '.join(edits))
    return text, None


def main(src, dst):
    text = open(src, encoding='utf-8').read()
    orig = text

    # ---- T1: _APPS7 改成按 MINIMAL 分支 -------------------------------------
    m = re.search(r'^_APPS7="([^"]*)"\n', text, re.M)
    if not m:
        print('FAIL T1: 找不到 _APPS7= 定义行')
        return 1
    full = m.group(1)
    minimal = ' '.join(p for p in full.split() if p in ('com.mixplorer', 'com.aurora.store')) \
        or 'com.mixplorer com.aurora.store'
    if 'com.mixplorer' not in full or 'com.aurora.store' not in full:
        print('FAIL T1: 原清单里没有 MiXplorer/Aurora，需人工确认')
        return 1
    repl = (
        MINIMAL_BLOCK +
        WIFI_ON_BLOCK +
        '\n# setup.sh 装完后的复查清单。极简版只留 2 个包 —— 仍按 7 个包判据的话，\n'
        '# 每次开机都会删 /data/setupcompleted 重跑 setup.sh（模拟器永远装不上）。\n'
        'if [ "$MINIMAL" = 1 ]; then\n'
        '    _APPS7="%s"\n'
        'else\n'
        '    _APPS7="%s"\n'
        'fi\n' % (minimal, full)
    )
    text = text[:m.start()] + repl + text[m.end():]

    # ---- T4: 输入法/无障碍去掉 com.llj.ngpime ------------------------------
    text, err = patch_ime(text)
    if err:
        print('FAIL ' + err)
        return 1

    # ---- T2: ⑫b 的 install_emu 调用整段跳过 --------------------------------
    start = text.find('install_emu xyz.aethersx2.android')
    endm = 'install_emu org.vita3kplus.emulator'
    end = text.find(endm)
    if start < 0 or end < 0:
        print('FAIL T2: 找不到 install_emu 调用段')
        return 1
    end = text.index('\n', end) + 1
    span = text[start:end]
    n_calls = span.count('install_emu ')
    wrapped = (
        'if [ "$MINIMAL" = 1 ]; then\n'
        '    # 极简镜像里没有这些 apk（/etc/ngp/emulators 已删），整段跳过\n'
        '    log -t $TAG "minimal image: emulator auto-install disabled"\n'
        'else\n'
        + span +
        'fi\n'
    )
    text = text[:start] + wrapped + text[end:]

    # ---- T5: 首启安装只做一次（provisioned 闸门）---------------------------
    # 现象：玩家卸载 apps.list 里的应用，重启又被装回来。
    # 链路：ngp_postwizard 每次 boot_completed 都跑，_setup_missing 非空就删
    #       /data/setupcompleted；下次开机主块发现 marker 不在 -> 再跑 setup.sh -> 重装。
    text, err = patch_provisioned(text)
    if err:
        print('FAIL ' + err)
        return 1

    # ---- 断言 ---------------------------------------------------------------
    if text.count('"$MINIMAL" = 1') < 2 or 'MINIMAL=1' not in text:
        print('FAIL: MINIMAL 判定没有生效')
        return 1
    if text.count('install_emu xyz.aethersx2.android') != 1:
        print('FAIL: install_emu 段被重复包裹')
        return 1

    open(dst, 'w', encoding='utf-8', newline='\n').write(text)

    # ---- sh -n --------------------------------------------------------------
    r = subprocess.run(['sh', '-n', dst], capture_output=True, text=True)
    if r.returncode != 0:
        print('FAIL sh -n: %s' % (r.stderr.strip()))
        return 1

    # ---- 变更摘要 -----------------------------------------------------------
    diff = list(difflib.unified_diff(orig.splitlines(), text.splitlines(),
                                     'orig', 'patched', lineterm='', n=1))
    added = sum(1 for l in diff if l.startswith('+') and not l.startswith('+++'))
    removed = sum(1 for l in diff if l.startswith('-') and not l.startswith('---'))
    if '"$NGP_IME:' in text or '\nA11Y=com.llj.ngpime' in text:
        print('FAIL: 手柄拼音引用没清干净')
        return 1
    if 'wifi-default-on' not in text:
        print('FAIL: Wi-Fi 默认开启块没写进去')
        return 1
    print('  patch_fixup: %d 行 -> %d 行（+%d / -%d），包裹 %d 条 install_emu，sh -n OK'
          % (len(orig.splitlines()), len(text.splitlines()), added, removed, n_calls))
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
