#!/usr/bin/env bash
# burn-tf.sh —— 把 v44-minimal 整套写进 TF 卡，并回读校验
#
# 用法：
#   sudo bash burn-tf.sh                 # 默认目标 /dev/sda
#   sudo bash burn-tf.sh /dev/sdb        # 指定目标
#   sudo DRY=1 bash burn-tf.sh           # 只做安全检查、打印计划，不写盘
#
# 安全检查（任一不过直接退出）：
#   · 目标不是 nvme / 不是根设备所在盘
#   · /sys/block/<dev>/removable = 1（可移动介质）
#   · 容量 ≥ 镜像大小
# 写盘后：回读 cmp 逐字节比对 + sgdisk -v 复核分区表
set -euo pipefail

IMG=${IMG:-/home/llj503/ngp45htgammaos/GammaOSCore-NGP45HT-20261204-v44r10-minimal.img}
TARGET=${1:-/dev/sda}
DRY=${DRY:-0}
EXPECT_MD5=7cd74bcb698e25736c304fd449aec6ab

die() { echo "!! $*" >&2; exit 1; }
[ -f "$IMG" ] || die "镜像不存在：$IMG"
[ -b "$TARGET" ] || die "$TARGET 不是块设备（读卡器插好了吗？lsblk 看一下）"

IMG_SIZE=$(stat -c %s "$IMG")
DEV_NAME=$(basename "$TARGET")
SYS=/sys/block/$DEV_NAME

# --- 安全闸门 -------------------------------------------------------------
case "$DEV_NAME" in
    nvme*|mmcblk0) die "$TARGET 看起来是系统盘命名，拒绝写入" ;;
esac
ROOT_SRC=$(findmnt -no SOURCE / 2>/dev/null || true)
case "$ROOT_SRC" in
    "$TARGET"*) die "$TARGET 承载根文件系统（$ROOT_SRC），拒绝写入" ;;
esac
[ -r "$SYS/removable" ] || die "读不到 $SYS/removable，无法确认可移动介质"
[ "$(cat "$SYS/removable")" = "1" ] || die "$TARGET 不是可移动介质（removable=0），拒绝写入"
DEV_SIZE=$(blockdev --getsize64 "$TARGET")
[ "$DEV_SIZE" -ge "$IMG_SIZE" ] || die "卡容量不足：卡 $DEV_SIZE < 镜像 $IMG_SIZE"
[ "$(blockdev --getro "$TARGET")" = "0" ] || die "$TARGET 处于只读状态（写保护开关？）"

MODEL=$(tr -d '\n' < "$SYS/device/model" 2>/dev/null || echo unknown)
TRAN=$(lsblk -dno TRAN "$TARGET" 2>/dev/null || echo unknown)

echo "== 目标 =="
echo "  设备   : $TARGET  ($MODEL, $TRAN)"
echo "  容量   : $(( DEV_SIZE / 1024 / 1024 / 1024 )) GiB"
echo "  镜像   : $IMG"
echo "  镜像量 : $(( IMG_SIZE / 1024 / 1024 )) MiB"
echo "== 卡上现有分区 =="
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$TARGET" | sed 's/^/  /'

if [ "$DRY" = 1 ]; then
    echo "== DRY：检查全过，未写盘。去掉 DRY=1 再跑。"
    exit 0
fi

echo
echo "⚠️  即将整盘覆写 $TARGET，卡上原有分区/数据全部消失且不可恢复。"
echo "    这里不做交互确认（脚本化烧录），要取消请立刻 Ctrl-C，5 秒后继续…"
sleep 5

# --- 卸载该盘所有已挂载分区 ------------------------------------------------
echo "== 卸载 $TARGET 上的分区 =="
while read -r mp; do
    [ -n "$mp" ] || continue
    echo "  umount $mp"
    umount "$mp" || umount -l "$mp" || die "卸载 $mp 失败"
done < <(lsblk -lnpo MOUNTPOINTS "$TARGET" | sed '/^$/d')

# --- 写盘 ----------------------------------------------------------------
echo "== dd 写盘（bs=4M, direct, fsync）=="
dd if="$IMG" of="$TARGET" bs=4M oflag=direct conv=fsync status=progress
sync
echo "  写完，块设备缓存已刷"

# --- 回读逐字节校验 -------------------------------------------------------
echo "== 回读校验（cmp $TARGET 前 $IMG_SIZE 字节）=="
if cmp -n "$IMG_SIZE" "$TARGET" "$IMG"; then
    echo "  OK  回读与镜像逐字节一致"
else
    die "回读不一致，卡可能有问题（换卡或用 Rufus DD 再试）"
fi
echo "  md5(img) = $(md5sum "$IMG" | awk '{print $1}')  （期望 $EXPECT_MD5）"

# --- 分区表复核 -----------------------------------------------------------
echo "== 分区表 =="
blockdev --rereadpt "$TARGET" 2>/dev/null || true
sgdisk -v "$TARGET" 2>&1 | tail -3 | sed 's/^/  /'
sgdisk -p "$TARGET" 2>/dev/null | sed -n '/^Number/,$p' | sed 's/^/  /'

echo
echo "== 完成。拔卡插回 NGP45HT，插电开机即可（首启会跑向导 + 装 MiXplorer/Aurora）。"
echo "   注意：本镜像不含任何模拟器，LANGOS 点卡片不会有反应，属预期。"
