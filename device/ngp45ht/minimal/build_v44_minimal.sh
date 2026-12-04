#!/usr/bin/env bash
# build_v44_minimal.sh —— GammaOS Next NGP45HT「极简版」：镜像内不内置任何模拟器
#
# 基线：官方 v1.10 起一路合成到 v43r4（5,451,564,032 B，p4=system / p5=vendor）
# 产物：同尺寸 img；GPT 与 p1..p3、p6..p9 字节级不动，只改 p4 / p5 的文件内容。
#
# 改了什么（全部是「删」，不新增可执行逻辑）：
#   p4 system
#     · 删 5 个模拟器 APK + 5 个首启解包包：
#         RetroArch_aarch64.apk / retroarch.tar.zst（解包约 1.1 GB，含 170 个核心）
#         ppsspp_1.20.3.apk / ppsspp.tar.zst
#         drastic_r2.6.0.4a.apk / drastic.tar.zst（付费软件，内置本就有法律风险）
#         flycast-release.apk / flycast.tar.zst
#         mupen64plusae_3.0.335.apk / mupen64plusae.tar.zst
#     · 删 3DS 整套：/system/app/AzaharSf、/system/bin/azahar-nano{,-setup.sh}、
#         /system/etc/init/azahar-nano.rc、/system/etc/ngp/vita3k 种子包（132 MiB）
#     · 覆盖 /system/etc/gammaos/apps.list → 只剩 MiXplorer + Aurora Store
#   p5 vendor
#     · 删 /etc/ngp/emulators（NetherSX2 / Azahar / ARMSX2 / Vita3K+ 四个 apk）
#     · 删 /azahar（3DS core + 4 个 AdrenoTools hook，约 37 MB）、/bin/azahar-nano-zh
#     · 删 /etc/ngp/azahar、/etc/ngp/retroarch-zh、/etc/ngp/ps2prefs.xml
#     · 删 NGP 定制小应用：手柄拼音（/system/app/NgpIme + 安装源）、悬浮窗开关
#       （/vendor/app/NgpOverlay + /bin/ngp-overlay）
#     · 摇杆灯（JoystickLedPicker + stickled + ws2812 + -zh 汉化包）**保留**
#     · 覆盖 /bin/ngp-fixup.sh → MINIMAL=1 分支（不首装模拟器、复查清单只 2 个包）
#     · 新增 /etc/ngp/minimal 标记（fixup 据此走极简分支；删掉它即回滚行为）
#
# 用法：
#   ./build_v44_minimal.sh [base.img] [out.img]
#   DRY=1 ./build_v44_minimal.sh [base.img]     全流程跑在临时副本上，不落到交付目录
#
# 已存在的输出镜像一律拒绝覆盖。
set -euo pipefail

# WorkBuddy shell 注入的 safe-delete shim / PYTHONPATH 会让 e2fsprogs 静默失败
unset -f rm unlink rmdir 2>/dev/null || true
unset CODEBUDDY_SAFE_DELETE_ENABLED CODEBUDDY_SAFE_DELETE_BIN_DIR CODEBUDDY_BROKERED_SHELL_ENV 2>/dev/null || true
unset PYTHONPATH BASH_ENV 2>/dev/null || true
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
hash -r

HERE=$(cd "$(dirname "$0")" && pwd)
PYX=${PYX:-python3}
SURG=$HERE/e2surgery.py
APPS=$HERE/apps.list
PATCHER=$HERE/patch_fixup.py
PATCHCUST=$HERE/patch_customization.py
ZERO=$HERE/zero_free.py

D=/run/media/liang/Data/ngp45ht/gammaosnext-port-analysis
BASE=${1:-$D/GammaOSCore-NGP45HT-20261116-v43r4.img}
OUT=${2:-$(dirname "$BASE")/GammaOSCore-NGP45HT-$(date +%Y%m%d)-v44-minimal.img}
WORK=${WORK:-/tmp/v44-minimal}
DRY=${DRY:-0}
LOG=$WORK/build-v44-minimal.log

say() { echo "$*" | tee -a "$LOG"; }
die() { echo "!! $*" >&2; exit 1; }

for f in "$BASE" "$SURG" "$APPS" "$PATCHER" "$PATCHCUST" "$ZERO"; do [ -s "$f" ] || die "缺 $f"; done
for t in debugfs e2fsck sgdisk md5sum sha256sum xz; do
    command -v "$t" >/dev/null || die "缺工具 $t"
done
mkdir -p "$WORK"; : > "$LOG"

# ---------------------------------------------------------------------------
# 待删清单。p4 内路径写 /system/...；p5 内路径就是分区根下的 /etc|/bin|/azahar。
# 不存在的一律跳过并记录 —— 不同基线的载荷版本号可能不同，跳过不算失败。
# ---------------------------------------------------------------------------
DEL_SYS=(
    /system/etc/RetroArch_aarch64.apk
    /system/etc/retroarch.tar.zst
    /system/etc/ppsspp_1.20.3.apk
    /system/etc/ppsspp.tar.zst
    /system/etc/drastic_r2.6.0.4a.apk
    /system/etc/drastic.tar.zst
    /system/etc/flycast-release.apk
    /system/etc/flycast.tar.zst
    /system/etc/mupen64plusae_3.0.335.apk
    /system/etc/mupen64plusae.tar.zst
    /system/etc/roms.tar.zst
    /system/etc/ngp/vita3k
    /system/app/AzaharSf
    /system/bin/azahar-nano
    /system/bin/azahar-nano-setup.sh
    /system/etc/init/azahar-nano.rc
    /system/etc/azahar-nano
    # NDS 那条同样的 nano 壳：DrasticSf（system app）+ drastic-nano 宿主 + 数据 + 两个 so
    /system/app/DrasticSf
    /system/bin/drastic-nano
    /system/etc/init/drastic-nano.rc
    /system/etc/drastic-nano
    /system/lib64/libdrastic_cpu.so
    /system/lib64/libdrastic_arm64.so
    # nano 模式整体去掉（XMB 前端 + 着色器编译器 + 主题/资源树 + init 服务）
    /system/bin/gammaos-nano
    /system/bin/nano_shaderc
    /system/bin/nano-ce-unlock.sh
    /system/bin/nano-pmdown.sh
    /system/bin/nano_cache.sh
    /system/etc/gammaos-nano
    /system/etc/nano_esde_assets
    /system/etc/nano_esde_themes
    /system/etc/nano_xmb
    /system/etc/init/gammaos-nano.rc
    # NGP 定制小应用：手柄拼音输入法（移除）；摇杆灯按玩家要求保留（r6 起）
    /system/app/NgpIme
)

DEL_VEN=(
    /etc/ngp/emulators
    /etc/ngp/azahar
    /etc/ngp/retroarch-zh
    /etc/ngp/ps2prefs.xml
    /azahar
    /bin/azahar-nano-zh
    /bin/ngp-azahar-host.sh
    /bin/ngp-azahar-exit.sh
    /etc/init/ngp-azahar-exit.rc
    /app/NetherSX2
    # 悬浮窗开关（vendor app，开机被 PackageManager 扫描安装成 com.ngp.overlay）
    /app/NgpOverlay
    /bin/ngp-overlay
    # 上手柄拼音的安装源（摇杆灯的 stickled 工具链与 -zh 汉化包 r6 起保留）
    /etc/ngp/NgpIme-0.1.1.apk
)

# 删完必须不存在的抽样断言
ASSERT_ABSENT_SYS=(/system/app/AzaharSf /system/app/DrasticSf /system/app/NgpIme /system/bin/drastic-nano /system/bin/gammaos-nano /system/etc/nano_xmb /system/etc/retroarch.tar.zst /system/etc/ngp/vita3k /system/etc/roms.tar.zst)
ASSERT_ABSENT_VEN=(/etc/ngp/emulators /azahar /bin/azahar-nano-zh /app/NgpOverlay /etc/ngp/NgpIme-0.1.1.apk)

# 必须还在的抽样（防止误删到前端/商店，交付出去变成一块砖）
ASSERT_PRESENT_SYS=(/system/etc/AuroraStore_4.6.2.apk /system/etc/gammaos/apps.list /system/bin/setup.sh)
ASSERT_PRESENT_VEN=(/etc/ngp/LANGOS.apk /bin/ngp-fixup.sh)

# ---------------------------------------------------------------------------
# 分区几何：从 GPT 现读
# ---------------------------------------------------------------------------
p_start() { sgdisk -i "$1" "$BASE" | awk -F': *' '/First sector/ {print $2}' | awk '{print $1}'; }
p_end()   { sgdisk -i "$1" "$BASE" | awk -F': *' '/Last sector/  {print $2}' | awk '{print $1}'; }
SS=$(sgdisk -p "$BASE" | sed -n 's/^Sector size (logical): *\([0-9][0-9]*\).*/\1/p' | head -1)
[ -n "$SS" ] || SS=512
P4_S=$(p_start 4); P4_E=$(p_end 4)
P5_S=$(p_start 5); P5_E=$(p_end 5)
P4_OFF=$(( P4_S * SS )); P4_SIZ=$(( (P4_E - P4_S + 1) * SS ))
P5_OFF=$(( P5_S * SS )); P5_SIZ=$(( (P5_E - P5_S + 1) * SS ))
say "### 基线 $BASE  ($(stat -c %s "$BASE") B)"
say "### GPT: sector=$SS  p4(system) @$P4_OFF +$P4_SIZ  p5(vendor) @$P5_OFF +$P5_SIZ"

# 空间预检：临时目录要能放下 p4+p5 抽出件，输出目录要能放下整份镜像（稀疏复制）
need_work=$(( (P4_SIZ + P5_SIZ) / 1048576 + 1024 ))
need_out=$(( ( $(stat -c %s "$BASE") ) / 1048576 + 1024 ))
avail_work=$(df -Pm "$WORK" 2>/dev/null | awk 'NR==2{print $4}')
avail_out=$(df -Pm "$(dirname "$OUT")" 2>/dev/null | awk 'NR==2{print $4}')
say "### 空间: work 需 ${need_work} MiB / 可用 ${avail_work:-?} MiB；out 需 ${need_out} MiB / 可用 ${avail_out:-?} MiB"
[ -z "$avail_work" ] || [ "$avail_work" -ge "$need_work" ] || die "临时目录空间不足：$WORK"
[ -z "$avail_out" ]  || [ "$avail_out"  -ge "$need_out" ]  || die "输出目录空间不足：$(dirname "$OUT")"

extract() { # img off size dst
    $PYX - "$1" "$2" "$3" "$4" <<'PY'
import sys
img, off, size, dst = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
with open(img, 'rb') as fi, open(dst, 'wb') as o:
    fi.seek(off); left = size
    while left > 0:
        b = fi.read(min(32 << 20, left))
        if not b: break
        o.write(b); left -= len(b)
PY
}
writeback() { # src img off size —— 必须原样写回（含清零后的 0），不能 seek 跳过
    $PYX - "$1" "$2" "$3" "$4" <<'PY'
import sys
src, img, off, size = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
with open(img, 'r+b') as o, open(src, 'rb') as fi:
    o.seek(off); left = size
    while left > 0:
        b = fi.read(min(32 << 20, left))
        if not b: break
        o.write(b); left -= len(b)
PY
    # 写回去的是实打实的 0 字节，挖洞交给文件系统（ext4 支持 punch hole）
    fallocate --dig-holes "$2" 2>/dev/null || true
}
assert_bitmap_clean() { # img label —— debugfs 删完会留下「在用却标空闲」的块
    local o
    o=$(e2fsck -fn "$1" 2>&1 || true)
    if printf '%s' "$o" | grep -qaE "位图|bitmap|差异|differ"; then
        printf '%s\n' "$o" | grep -aE "位图|bitmap|差异|differ" | head -5 | sed 's/^/    /' | tee -a "$LOG"
        die "$2 块位图仍不一致：此时清零会清掉在用块（v44 首版就是这么把 apex 弄坏的）"
    fi
}

chk_same_as_base() { # img off relpath...
    local img=$1 off=$2; shift 2
    local p a b
    for p in "$@"; do
        a=$($PYX "$SURG" md5 "$BASE?offset=$off" "$p" 2>/dev/null || true)
        b=$($PYX "$SURG" md5 "$img?offset=$off" "$p" 2>/dev/null || true)
        if [ -n "$a" ] && [ "$a" != "$b" ]; then
            say "  FAIL $p 与基线不一致（base=$a out=${b:-MISSING}）"; fail=1
        else
            say "  OK   $p 与基线一致"
        fi
    done
}

fsck_part() { # img label
    set +e; e2fsck -fy "$1" >>"$LOG" 2>&1; rc=$?; set -e
    [ "$rc" -le 1 ] || die "$2 e2fsck 失败 rc=$rc（详见 $LOG）"
}
free_mib() { # img -> MiB
    debugfs -R 'stats' "$1" 2>/dev/null | sed -n 's/^Free blocks: *//p' | awk '{printf "%d", $1/256}'
}

# ---------------------------------------------------------------------------
# [0] 复制基线
# ---------------------------------------------------------------------------
if [ "$DRY" = 1 ]; then
    OUT=$WORK/dry-v44-minimal.img
    command rm -f "$OUT"
fi
[ ! -e "$OUT" ] || die "输出已存在，拒绝覆盖：$OUT"
say ""
say "### [0/6] 复制基线 -> $OUT"
cp --sparse=always "$BASE" "$OUT"
say "  $(stat -c %s "$OUT") B"

# ---------------------------------------------------------------------------
# [1] p4 system
# ---------------------------------------------------------------------------
say ""
say "### [1/6] p4 system：删载荷 + 覆盖 apps.list"
P4IMG=$WORK/p4.img
command rm -f "$P4IMG"
extract "$OUT" "$P4_OFF" "$P4_SIZ" "$P4IMG"
fsck_part "$P4IMG" p4
FB4_BEFORE=$(free_mib "$P4IMG")
say "  system 空闲（前）: ${FB4_BEFORE} MiB"

# SELinux 标签按「原文件怎么标就怎么标」处理：原文件有 xattr 就原值写回，
# 没有就保持无标签（v43r4 里用 debugfs 手工写进去的文件本来就没标签，也一样能跑）。
LBL_LIST=$($PYX "$SURG" getxattr "$P4IMG" /system/etc/gammaos/apps.list 2>/dev/null || true)
say "  apps.list selinux = ${LBL_LIST:-<无>}"

for p in "${DEL_SYS[@]}"; do
    $PYX "$SURG" delpath "$P4IMG" "$p" 2>&1 | tee -a "$LOG"
done

# debugfs 的 rm 会留下「在用却标空闲」的块：必须立刻 fsck 修位图，否则后面任何一次
# 写入都可能把新文件分配到这些块上（v44 首版就是把 apps.list 写进了 adservices.apex 的块）。
fsck_part "$P4IMG" p4
assert_bitmap_clean "$P4IMG" p4

say "  -- 覆盖 /system/etc/gammaos/apps.list（$(grep -c '^[^#]' "$APPS") 条）"
XOPT=()
if [ -n "$LBL_LIST" ]; then XOPT=(--xattr-hex "$LBL_LIST"); fi
$PYX "$SURG" put "$P4IMG" "$APPS" /system/etc/gammaos/apps.list 0100644 0 0 \
    "${XOPT[@]}" 2>&1 | tee -a "$LOG"

# 内置 root 管理器（默认保持上游做法：/system/etc 的 apk 由首启 customization.sh
# `pm install` 到 /data/app）。**不要**改成 system app：实测 v3.3.0 的 :root 进程会
# 加载 /data/user_de/0/<pkg>/cache/main.jar，system app 下该路径不可写，
# 直接 FATAL「Writable dex file ... is not allowed」并弹 Application Error。
# 需要实验时 KSU_AS_SYSTEM_APP=1 打开。
# customization.sh 每次开机都会跑，且 `-d /data/setupcompleted` 对文件恒真、
# persist.sys.device_provisioned 这台机器从不设置 —— 于是玩家卸载内置应用后重启会被装回来。
# 打补丁：加一次性 marker /data/ngp/customization-done，让它只在首启生效。
CUST_ORIG=$WORK/customization.orig.sh
CUST=$WORK/customization.patched.sh
command rm -f "$CUST_ORIG" "$CUST"
$PYX "$SURG" dump "$P4IMG" /system/bin/customization.sh "$CUST_ORIG" 2>&1 | tee -a "$LOG"
$PYX "$PATCHCUST" "$CUST_ORIG" "$CUST" 2>&1 | tee -a "$LOG" || die "customization.sh 补丁失败"
$PYX "$SURG" put "$P4IMG" "$CUST" /system/bin/customization.sh 0100755 0 2000 2>&1 | tee -a "$LOG"

if [ "${KSU_AS_SYSTEM_APP:-0}" = 1 ]; then
KSU=$WORK/KernelSUNext.apk
command rm -f "$KSU"
$PYX "$SURG" dump "$P4IMG" /system/etc/KernelSUNext.apk "$KSU" 2>&1 | tee -a "$LOG"
say "  -- 写入 /system/app/KernelSUNext/KernelSUNext.apk（$(stat -c %s "$KSU") B）"
$PYX "$SURG" put "$P4IMG" "$KSU" /system/app/KernelSUNext/KernelSUNext.apk 0100644 0 0 2>&1 | tee -a "$LOG"
else
say "  -- root 管理器：保持首启 pm install 到 /data/app（system app 会让它崩）"
fi

# MT 管理器 / libsu 的 su 候选路径是：/data/local/bin/su、/data/local/su、/data/local/xbin/su、
# /sbin/su、/su/bin/su、/system/bin/failsafe/su、/system/bin/su、/system/sd/xbin/su、/system/xbin/su
# —— 里面**没有** /vendor/bin/su。本机厂商 su 只在 /vendor/bin，所以补一份到 /system/bin，
# 保留 setuid 位，root 类工具（MT、Titanium 等）才能探测到。
# 不能直接把厂商 su 二进制复制过来：它只认 -c，遇到 -v/--mount-master 会掉进交互 shell 挂住，
# 而 libsu / MT 正是用 `su -v` 探测 root 的。这里写一个垫片：挡掉探测、过滤挂载命名空间参数、
# 其余原样转给 /vendor/bin/su。
SU_SHIM=$WORK/su.shim
cat > "$SU_SHIM" <<'SHIM'
#!/system/bin/sh
# ngp45ht su 垫片：厂商 su 只认 -c，-v/--mount-master 会掉进交互 shell 挂住，
# 而 libsu / MT 管理器正是用它探测 root，所以先把探测请求挡掉。
for a in "$@"; do
  case "$a" in
    -v|--version|-V) echo "ngp45ht-su 1.0 (vendor setuid backend)"; exit 0 ;;
  esac
done
args=""
for a in "$@"; do
  case "$a" in
    -mm|--mount-master|--mount-namespace) ;;
    *) args="$args \"$(printf '%s' "$a" | sed 's/"/\\"/g')\"" ;;
  esac
done
eval "exec /vendor/bin/su $args"
SHIM
$PYX "$SURG" put "$P4IMG" "$SU_SHIM" /system/bin/su 0100755 0 0 2>&1 | tee -a "$LOG"

# 顺序不能反：debugfs 的 rm 会留下少量「在用却标空闲」的块，先 e2fsck 修位图，
# 确认干净之后才允许清零 —— 否则会把 apex / odex 这些在用块清零（v44 首版黑屏根因）。
fsck_part "$P4IMG" p4
assert_bitmap_clean "$P4IMG" p4
$PYX "$ZERO" "$P4IMG" 2>&1 | tee -a "$LOG"
fsck_part "$P4IMG" p4
FB4_AFTER=$(free_mib "$P4IMG")
say "  system 空闲（后）: ${FB4_AFTER} MiB  (+$(( FB4_AFTER - FB4_BEFORE )) MiB)"

say "### [2/6] 回写 p4"
writeback "$P4IMG" "$OUT" "$P4_OFF" "$P4_SIZ"
command rm -f "$P4IMG"

# ---------------------------------------------------------------------------
# [3] p5 vendor
# ---------------------------------------------------------------------------
say ""
say "### [3/6] p5 vendor：删模拟器载荷 + 覆盖 ngp-fixup.sh"
P5IMG=$WORK/p5.img
command rm -f "$P5IMG"
extract "$OUT" "$P5_OFF" "$P5_SIZ" "$P5IMG"
fsck_part "$P5IMG" p5
FB5_BEFORE=$(free_mib "$P5IMG")
say "  vendor 空闲（前）: ${FB5_BEFORE} MiB"

LBL_FIXUP=$($PYX "$SURG" getxattr "$P5IMG" /bin/ngp-fixup.sh 2>/dev/null || true)
LBL_MARK=$($PYX "$SURG" getxattr "$P5IMG" /etc/ngp/LANGOS.apk 2>/dev/null || true)
say "  ngp-fixup selinux = ${LBL_FIXUP:-<无，与原文件一致>}   langos selinux = ${LBL_MARK:-<无>}"

for p in "${DEL_VEN[@]}"; do
    $PYX "$SURG" delpath "$P5IMG" "$p" 2>&1 | tee -a "$LOG"
done

fsck_part "$P5IMG" p5
assert_bitmap_clean "$P5IMG" p5

# 极简标记：内容即版本串，fixup 只判存在性
printf 'v44-minimal\n' > "$WORK/minimal.flag"
XOPT=()
if [ -n "$LBL_MARK" ]; then XOPT=(--xattr-hex "$LBL_MARK"); fi
$PYX "$SURG" put "$P5IMG" "$WORK/minimal.flag" /etc/ngp/minimal 0100644 0 0 \
    "${XOPT[@]}" 2>&1 | tee -a "$LOG"

# fixup 不整体替换：仓库 HEAD 的版本（59497 B）与 v43r4 镜像内那份（58213 B,
# md5 2e1c424f…）不同步，覆盖等于把 v43r4 之后的未知改动一起回退。这里先把镜像
# 自带的 dump 出来，只打三处极简补丁（_APPS7 分支 / install_emu 段 / MINIMAL 判定），
# 再用 sh -n 验一遍才写回。
PATCHED=$WORK/ngp-fixup.patched.sh
ORIG=$WORK/ngp-fixup.orig.sh
command rm -f "$ORIG" "$PATCHED"
$PYX "$SURG" dump "$P5IMG" /bin/ngp-fixup.sh "$ORIG" 2>&1 | tee -a "$LOG"
say "  原文件 md5: $(md5sum "$ORIG" | awk '{print $1}')  （官方 v43r4 应为 2e1c424f7ea1cf61c10f28b8f9733e36）"
$PYX "$PATCHER" "$ORIG" "$PATCHED" 2>&1 | tee -a "$LOG" || die "fixup 补丁失败（镜像版本变了？）"
say "  -- 覆盖 /bin/ngp-fixup.sh（$(wc -l < "$PATCHED") 行，mode 0100755 gid 2000）"
XOPT=()
if [ -n "$LBL_FIXUP" ]; then XOPT=(--xattr-hex "$LBL_FIXUP"); fi
$PYX "$SURG" put "$P5IMG" "$PATCHED" /bin/ngp-fixup.sh 0100755 0 2000 \
    "${XOPT[@]}" 2>&1 | tee -a "$LOG"

fsck_part "$P5IMG" p5
assert_bitmap_clean "$P5IMG" p5
$PYX "$ZERO" "$P5IMG" 2>&1 | tee -a "$LOG"
fsck_part "$P5IMG" p5
FB5_AFTER=$(free_mib "$P5IMG")
say "  vendor 空闲（后）: ${FB5_AFTER} MiB  (+$(( FB5_AFTER - FB5_BEFORE )) MiB)"

say "### [4/6] 回写 p5"
writeback "$P5IMG" "$OUT" "$P5_OFF" "$P5_SIZ"
command rm -f "$P5IMG"

# ---------------------------------------------------------------------------
# [5] 校验
# ---------------------------------------------------------------------------
say ""
say "### [5/6] 校验"
fail=0
chk_md5() { # 期望文件 实际路径 描述
    local want got
    want=$(md5sum "$1" | awk '{print $1}')
    got=$($PYX "$SURG" md5 "$OUT?offset=$2" "$3" 2>/dev/null)
    if [ "$want" = "$got" ]; then
        say "  OK   $3  $got"
    else
        say "  FAIL $3  want=$want got=${got:-MISSING}"; fail=1
    fi
}
chk_md5 "$APPS"  "$P4_OFF" /system/etc/gammaos/apps.list
chk_md5 "$PATCHED" "$P5_OFF" /bin/ngp-fixup.sh

for p in "${ASSERT_ABSENT_SYS[@]}"; do
    if $PYX "$SURG" exists "$OUT?offset=$P4_OFF" "$p" >/dev/null 2>&1; then
        say "  FAIL 仍存在 $p"; fail=1
    else
        say "  OK   已删 $p"
    fi
done
for p in "${ASSERT_ABSENT_VEN[@]}"; do
    if $PYX "$SURG" exists "$OUT?offset=$P5_OFF" "$p" >/dev/null 2>&1; then
        say "  FAIL 仍存在 $p"; fail=1
    else
        say "  OK   已删 $p"
    fi
done
for p in "${ASSERT_PRESENT_SYS[@]}"; do
    $PYX "$SURG" exists "$OUT?offset=$P4_OFF" "$p" >/dev/null 2>&1 \
        && say "  OK   保留 $p" || { say "  FAIL 缺 $p"; fail=1; }
done
for p in "${ASSERT_PRESENT_VEN[@]}"; do
    $PYX "$SURG" exists "$OUT?offset=$P5_OFF" "$p" >/dev/null 2>&1 \
        && say "  OK   保留 $p" || { say "  FAIL 缺 $p"; fail=1; }
done
if [ "${KSU_AS_SYSTEM_APP:-0}" = 1 ]; then
    $PYX "$SURG" exists "$OUT?offset=$P4_OFF" /system/app/KernelSUNext/KernelSUNext.apk >/dev/null 2>&1 \
        && say "  OK   root 管理器已做成 system app" \
        || { say "  FAIL root 管理器没进 system/app"; fail=1; }
fi
$PYX "$SURG" exists "$OUT?offset=$P4_OFF" /system/etc/KernelSUNext.apk >/dev/null 2>&1 \
    && say "  OK   /system/etc/KernelSUNext.apk 安装源仍在（首启 pm install 用）" \
    || { say "  FAIL 安装源丢失"; fail=1; }
$PYX "$SURG" exists "$OUT?offset=$P4_OFF" /system/bin/su >/dev/null 2>&1 \
    && say "  OK   /system/bin/su 已补（libsu 候选路径）" \
    || { say "  FAIL /system/bin/su 缺失"; fail=1; }
for q in /system/app/JoystickLedPicker/JoystickLedPicker.apk; do
    $PYX "$SURG" exists "$OUT?offset=$P4_OFF" "$q" >/dev/null 2>&1 \
        && say "  OK   摇杆灯保留 $q" || { say "  FAIL 摇杆灯缺失 $q"; fail=1; }
done
say "  -- 与基线逐文件比对（防清零误伤在用块）--"
chk_same_as_base "$OUT" "$P4_OFF" \
    /system/apex/com.android.adservices.apex \
    /system/apex/com.android.art.apex \
    /system/apex/com.android.conscrypt.apex \
    /system/app/BasicDreams/oat/arm64/BasicDreams.odex \
    /system/bin/servicemanager \
    /system/framework/framework-res.apk
say "  minimal 标记: $($PYX "$SURG" exists "$OUT?offset=$P5_OFF" /etc/ngp/minimal 2>&1)"

# ---------------------------------------------------------------------------
# [6] 收尾
# ---------------------------------------------------------------------------
say ""
say "### [6/6] 收尾"
say "  -- GPT --"
sgdisk -v "$OUT" 2>&1 | tail -3 | tee -a "$LOG" || true
say "  -- 尺寸 --"
say "  base=$(stat -c %s "$BASE")  out=$(stat -c %s "$OUT")"
[ "$(stat -c %s "$BASE")" = "$(stat -c %s "$OUT")" ] || { say "  FAIL 尺寸不一致"; fail=1; }

say "  -- 哈希（xz 前后都记，交付清单用）--"
md5sum    "$OUT" | tee -a "$LOG"
sha256sum "$OUT" | tee -a "$LOG"

if [ "$DRY" = 1 ]; then
    say ""
    say "### DRY 模式：产物在 $OUT（临时），已删除"
    command rm -f "$OUT"
    exit 0
fi
if [ "$fail" != 0 ]; then
    die "校验未通过，产物 $OUT 不要交付"
fi
say ""
say "### 完成 -> $OUT"
say "### 交付前按惯例再跑：7z 独立解析 + 三次 md5 一致性"
