#!/usr/bin/env bash
# verify-device.sh —— 插上 NGP45HT（adb 已连）后跑一遍，输出 PASS/FAIL 表
#
# 用法：
#   bash verify-device.sh            # 本机 adb
#   bash verify-device.sh > v.log    # 存下来贴给我
#
# 只读，不改设备。任何一项 FAIL 都会在最后汇总。
set -uo pipefail

EXPECT_APEX=a3bd9e42756561910e5ba1301250fd13     # r2 正确值（r1 坏值 2f2b90f6…）
EXPECT_FIXUP=c8493185c22f768e30b16a13ed4b6f77    # 极简版 ngp-fixup.sh
PASS=0; FAIL=0; WARN=0

sh_() { adb shell "$@" 2>/dev/null | tr -d '\r'; }
ok()   { printf '  \033[32mPASS\033[0m  %-42s %s\n' "$1" "${2:-}"; PASS=$((PASS+1)); }
no()   { printf '  \033[31mFAIL\033[0m  %-42s %s\n' "$1" "${2:-}"; FAIL=$((FAIL+1)); }
warn() { printf '  \033[33mWARN\033[0m  %-42s %s\n' "$1" "${2:-}"; WARN=$((WARN+1)); }

echo "== 设备 =="
adb start-server >/dev/null 2>&1
DEVS=$(adb devices | awk 'NR>1 && $2=="device"{print $1}')
if [ -z "$DEVS" ]; then
    no "adb 设备" "没有 device 状态的设备（unauthorized / offline？）"
    echo; echo "汇总: PASS=0 FAIL=1 —— 先解决 adb 连接"; exit 1
fi
ok "adb 设备" "$DEVS"
MODEL=$(sh_ getprop ro.product.model); BUILD=$(sh_ getprop ro.build.display.id)
echo "         model=$MODEL  build=$BUILD"

echo "== 启动 =="
BC=$(sh_ getprop sys.boot_completed)
[ "$BC" = "1" ] && ok "sys.boot_completed" "1" || no "sys.boot_completed" "${BC:-空}"
INIT=$(sh_ getprop init.svc.zygote)
[ "$INIT" = "running" ] && ok "zygote" "running" || no "zygote" "${INIT:-?}"

echo "== 镜像完整性（关键：区分 r1 / r2）=="
APEX=$(sh_ md5sum /system/apex/com.android.adservices.apex | awk '{print $1}')
if [ "$APEX" = "$EXPECT_APEX" ]; then
    ok "adservices.apex md5" "$APEX"
else
    no "adservices.apex md5" "${APEX:-读不到}（r1 坏值 2f2b90f6…，需重刷 r2）"
fi
FIX=$(sh_ md5sum /vendor/bin/ngp-fixup.sh | awk '{print $1}')
[ "$FIX" = "$EXPECT_FIXUP" ] && ok "ngp-fixup.sh md5" "$FIX" || no "ngp-fixup.sh md5" "${FIX:-读不到}"
MARK=$(sh_ ls /vendor/etc/ngp/minimal)
[ -n "$MARK" ] && ok "/vendor/etc/ngp/minimal" "存在" || no "/vendor/etc/ngp/minimal" "缺失（fixup 不会走极简分支）"
APPS=$(sh_ grep -c '^[^#]' /system/etc/gammaos/apps.list)
[ "$APPS" = "2" ] && ok "apps.list 行数" "2" || no "apps.list 行数" "${APPS:-?}（应为 2）"

echo "== 模拟器是否真的清干净 =="
EMU=$(sh_ pm list packages | grep -icE 'retroarch|ppsspp|drastic|flycast|mupen|aethersx2|armsx2|azahar|vita3k|com\.armsx2')
[ "$EMU" = "0" ] && ok "已装模拟器包" "0" || { no "已装模拟器包" "$EMU 个残留"; sh_ pm list packages | grep -iE 'retroarch|ppsspp|drastic|flycast|mupen|aethersx2|armsx2|azahar|vita3k' | sed 's/^/         /'; }

echo "== 该在的还在 =="
for p in com.mixplorer com.aurora.store com.retrofront com.llj.ngpime; do
    if sh_ pm path "$p" | grep -q package:; then ok "包 $p" "已装"; else no "包 $p" "缺失"; fi
done
HOME_ACT=$(sh_ cmd package resolve-activity -c android.intent.category.HOME | grep -m1 -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.]+')
case "$HOME_ACT" in
    com.retrofront/*) ok "HOME" "$HOME_ACT" ;;
    "") warn "HOME" "解析为空（可能还没设）" ;;
    *)  warn "HOME" "$HOME_ACT（不是 LANGOS）" ;;
esac

echo "== 预期内的“空” =="
ROMS=$(sh_ ls /sdcard/ROMs 2>/dev/null | wc -l | tr -d ' ')
[ "$ROMS" = "0" ] && ok "/sdcard/ROMs" "空目录（示例 ROM 已删）" || warn "/sdcard/ROMs" "$ROMS 项"
NANO=$(sh_ ls /system/bin/gammaos-nano /system/etc/nano_xmb 2>/dev/null | wc -l | tr -d ' ')
[ "$NANO" = "0" ] && ok "nano 组件" "已移除" || warn "nano 组件" "$NANO 个残留"

echo "== 日志里的硬伤 =="
LOG=$(adb logcat -d -b all 2>/dev/null | tr -d '\r')
for k in "apex.*(fail|corrupt|checksum)" "FATAL EXCEPTION" "Watchdog.*kill" "avc: *denied.*ngp-fixup"; do
    n=$(printf '%s' "$LOG" | grep -icE "$k")
    [ "$n" = "0" ] && ok "logcat: $k" "0" || warn "logcat: $k" "$n 条"
done
printf '%s' "$LOG" | grep -iE "apex.*(fail|corrupt|checksum)|FATAL EXCEPTION" | tail -5 | sed 's/^/         /'

echo "== 空间 =="
sh_ df -h /data | tail -1 | sed 's/^/         /'

echo
echo "汇总: PASS=$PASS  FAIL=$FAIL  WARN=$WARN"
[ "$FAIL" = "0" ] && echo "结论: 镜像正常。" || echo "结论: 有 FAIL，先看上面 FAIL 行；把整段输出贴给我。"
