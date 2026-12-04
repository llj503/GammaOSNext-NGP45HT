# v44-minimal —— A 档「极简」：镜像内不内置任何模拟器，nano 模式一并去掉

不重编系统，只对 v43r4 的 p4(system) / p5(vendor) 做**文件删除 + 两个文件覆盖**，
GPT 与 p1..p3、p6..p9 字节级不动。模拟器（含 RetroArch）与 nano 前端全部由玩家自行安装。

**已实跑出片（r9）**：`GammaOSCore-NGP45HT-20261204-v44r10-minimal.img`（5,451,564,032 B，xz 827 MiB，
比 v43r4 的 1.90 GiB 小 57.5%）。哈希与校验记录见仓库根 `SHA256SUMS-v44-minimal.txt`。
**r1 已作废**：它把 `adservices.apex` 的一个块清零，开机过 logo 后黑屏，详见「坑 3」。
r2 已在设备上验过开机与清空模拟器；r3 在其上追加两项体验改动（默认开 Wi-Fi、root 管理器内置）。

### r7–r9：root 探测、向导自动跳页、卸载返装

| 版本 | 改动 |
| --- | --- |
| r7 | 补 `/system/bin/su`（垫片脚本 0755）：MT管理器/libsu 只认 `/system/bin/su`、`/system/xbin/su`、`/sbin/su`、`/data/local/bin/su`，本机厂商 su 只在 `/vendor/bin/su`；且厂商 su 遇 `-v` 会掉进交互 shell 挂住，垫片负责回版本、丢 `-mm`、其余转给厂商 su |
| r8 | ① fixup 的「首启默认开 Wi-Fi」移到 `/data/setupcompleted` 之后 —— 开机就开会令向导网络页立刻自动跳到下一步；② `customization.sh` 加一次性 marker，避免每次开机 `pm install` 把玩家卸载的内置应用装回来 |
| r9 | r8 的 marker 写在 `/data/ngp/`（`root:root 0700`），而该服务以 **system uid** 跑，既 stat 不到也写不进，init 日志 `exited with status 1`；marker 改到 `/data/system/customization-done`，写入用 `touch` |

**MT 管理器的 root 最终没有解决**，且不是配置问题：

```
/su 执行链实测：MT(uid 10095) → /system/bin/su 垫片 → /vendor/bin/su
vendor su 返回：su: cannot set uid 0: Operation not permitted
```

`/vendor/bin/su` 是 4755、`/vendor` 无 `nosuid`、MT 进程 `NoNewPrivs=0` —— 但 app 进程仍拿不到 setuid 提权。
本机内核虽 `CONFIG_KSU=y`、176 个 `ksu_*` 符号，但 **sucompat 钩子没生效**（app 执行 `/system/bin/su`
跑的就是这个脚本，内核没拦截；此前 su 文件不存在时 `stat` 也没被伪造），即内核只在编译时开了 KSU、
调用点没打补丁。启动 ksud 无用，改 ramdisk 也无用（本机也没有 boot 分区：p1 uboot + p3 FAT 的
`Image`/`initrd.zst`/`extlinux.conf`）。真要 root 只能重编内核，已评估放弃。

### r6：摇杆灯恢复

按玩家反馈，r4/r5 删掉的摇杆灯整链在 r6 全部恢复：

| 恢复项 | 路径 |
| --- | --- |
| 设置界面 | `/system/app/JoystickLedPicker`（含 oat） |
| 汉化包 | `/vendor/etc/ngp/JoystickLedPicker-zh.apk`（`ngp-fixup.sh` ⑩ 段 bind 到上面的 apk） |
| LED 守护 | `/vendor/bin/ngp-stickled.sh`、`/vendor/bin/ws2812-common`、`/vendor/etc/init/ngp-stickled.rc` |

仍保持移除：手柄拼音（`NgpIme` + `/vendor/etc/ngp/NgpIme-0.1.1.apk`）、悬浮窗开关
（`/vendor/app/NgpOverlay` + `/vendor/bin/ngp-overlay`）、nano 全链、全部模拟器。

> 对应地，`p4` 空闲 1041 MiB、`p5` 空闲 201 MiB（比 r5 各少 ~3 / ~4 MiB，即灯效链的体积）。

### r5 事故修复：KernelSU 管理器不能做成 system app

r3/r4 曾把管理器预置到 `/system/app/KernelSUNext/`，实测 v3.3.0 **启动即崩**：

```
java.lang.SecurityException: Writable dex file
'/data/user_de/0/com.rifsxd.ksunext/cache/main.jar' is not allowed.
  → com.rifsxd.ksunext:root:0 FATAL，界面弹 Application Error
```

system app 的 device-encrypted 目录不可写 dex，而该版本 root 进程要从那里加载 `main.jar`。
r5 回退为上游做法：APK 留在 `/system/etc/KernelSUNext.apk`，首启 `customization.sh` 用
`pm install` 装到 `/data/app` —— 离线可用、管理器正常，代价是玩家能卸载。
（构建脚本留了 `KSU_AS_SYSTEM_APP=1` 开关做实验，默认关闭。）

顺带查清本机 root 的真实来源：`CONFIG_KSU=y` 但用户态没起（`/data/adb` 为空），
管理器界面显示 **「未安装」**；实际 root 来自厂商 setuid `/vendor/bin/su`（`-rwsr-xr-x root:root`），
所以 App 调 `su` 直接得 root、没有授权弹窗，KernelSU-Next 里也无从授权。

### r4 追加改动（去 NGP 定制小应用）

| 删掉 | 路径 |
| --- | --- |
| 手柄拼音输入法 | `/system/app/NgpIme`、`/vendor/etc/ngp/NgpIme-0.1.1.apk` |
| 悬浮窗开关 | `/vendor/app/NgpOverlay`（vendor app 扫描安装成 `com.ngp.overlay`）、`/vendor/bin/ngp-overlay` |
| 摇杆灯设置 | `/system/app/JoystickLedPicker`、`/vendor/etc/ngp/JoystickLedPicker-zh.apk`、`/vendor/bin/ngp-stickled.sh`、`/vendor/bin/ws2812-common`、`/vendor/etc/init/ngp-stickled.rc` |

连带改动（否则会指向不存在的组件）：

- `enabled_input_methods` 从 `ngpime:leanback:leankey` 缩成 `leanback:leankey`，去掉 `ime enable $NGP_IME`；
- `NgpKeyFilterService` 无障碍块改为「`pm path com.llj.ngpime` 存在才写」；
- 默认输入法自动落到 **AOSP leanback**（`IME_ID` 逻辑本来就是「ngpime 不在就用 AOSP」），手柄可操作，但只有英文 —— 需要中文输入得自己装输入法 APK；
- 电源灯 `ngp-powerled.sh` / `ngp-powerled.rc` 保留（只删摇杆灯那条 stickled 链路）。

### r3 追加改动

| 项 | 做法 | 校验方式 |
| --- | --- | --- |
| 首启默认开 Wi-Fi | `ngp-fixup.sh` 新增「⓪a-2」：`svc wifi enable`，成功后写 `/data/ngp/wifi-default-on`，只做一次（玩家之后关掉不会被强行打开） | 刷机后 `adb shell cmd wifi status` 应为 enabled；`/data/ngp/wifi-default-on` 存在 |
| 内置 root 管理器 | KernelSU-Next 管理器（`com.rifsxd.ksunext`）由首启 `pm install` 到 `/data/app` 改为预置 `/system/app/KernelSUNext/KernelSUNext.apk`（10,209,942 B）；`customization.sh` 的 `pm install` 加 `pm path … \|\|` 门控 | `adb shell pm path com.rifsxd.ksunext` 路径在 `/system/app/`；设置里该应用「卸载」为灰 |

> 内核侧 root 由 KernelSU 提供（`ro.rg52.root=kernelsu`，`/vendor/bin/su`），Magisk 那套
> 因为 boot 没打补丁用不了，镜像里的 `magisk.apk` 保持原样不动（`customization.sh` 在 kernelsu
> 分支会跳过它）。

## 交付物

| 文件 | 作用 |
| --- | --- |
| `build_v44_minimal.sh` | 一键出镜像：抽 p4/p5 → 删 → 覆盖 → 空闲块清零 → `e2fsck` → 回写 → md5/存在性断言 → 哈希 |
| `patch_fixup.py` | 在**镜像自带的那份** `ngp-fixup.sh` 上打三处极简补丁（不整体覆盖，见「坑 1」） |
| `zero_free.py` | 按块位图把已释放块清零（否则 xz 压不动、删掉的付费 APK 还能刨出来，见「坑 2」） |
| `e2surgery.py` | ext4 离线增删工具：递归删、写文件、SELinux 标签继承、md5 回读，全部带断言 |
| `apps.list` | 首启清单极简版：只留 MiXplorer + Aurora Store |
| `apps.list.v43r4.orig` | 原 7 条清单，留作对照 |
| `fixup.orig-v43r4.sh` | 从镜像里 dump 出的原版 fixup（md5 `2e1c424f…`，与官方 SHA256SUMS 一致） |
| `ngp-fixup.sh` | patch_fixup.py 的产物，1152 行，可直接 diff 审阅 |

## 改了什么（实测体积）

**p4 system —— 释放 1040 MiB**

| 项 | 体积 |
| --- | --- |
| `retroarch.tar.zst` + `RetroArch_aarch64.apk` | 340.3 + 174.9 MiB |
| `roms.tar.zst`（210 个示例 ROM） | 166.6 MiB |
| `ngp/vita3k/vita3k-plus-seed.tar.xz` | 125.7 MiB |
| `mupen64plusae` / `ppsspp` / `flycast` / `drastic` 的 apk + 解包包 | 42.8 + 42.8 + 29.8 + 12.5 MiB |
| **nano 模式**：`gammaos-nano` 6.5 MiB、`nano_shaderc` 1.9 MiB、`nano_xmb`（XMB 资源树：音频/波形/主题/字体）、`nano_esde_assets`、`nano_esde_themes`、`gammaos-nano/i18n`、`gammaos-nano.rc`、`nano-ce-unlock.sh`、`nano-pmdown.sh`、`nano_cache.sh` | ≈ 78 MiB |
| NDS 壳：`DrasticSf`、`drastic-nano`、`drastic-nano.rc`、`/system/etc/drastic-nano`（含 `usrcheat.dat` 13.1 MiB）、`libdrastic_cpu/arm64.so` | ≈ 17 MiB |
| 3DS 壳：`AzaharSf`（apk+oat）、`azahar-nano`、`azahar-nano-setup.sh`、`azahar-nano.rc`、`/system/etc/azahar-nano` | ≈ 1.2 MiB |
| `apps.list` → 2 行 | — |

**p5 vendor —— 释放 200 MiB**

| 项 | 体积 |
| --- | --- |
| `/etc/ngp/emulators/`：ARMSX2 71.5、Azahar 47.9、Vita3K+ 23.9、NetherSX2 20.6 MiB | 163.9 MiB |
| `/azahar/`：core `libazahar-nano-core.so` 36.2 MiB + 4 个 AdrenoTools hook | 36.5 MiB |
| `azahar-nano-zh`、`ngp-azahar-host.sh`、`ngp-azahar-exit.sh` + rc、`/etc/ngp/{azahar,retroarch-zh}`、`ps2prefs.xml` | < 1 MiB |
| 新增 `/etc/ngp/minimal` 标记、覆盖 `/bin/ngp-fixup.sh` | — |

**`ngp-fixup.sh` 只打三处**（`sh -n` 通过，镜像内也已复验）

1. 新增 `MINIMAL` 判定：`/vendor/etc/ngp/minimal` 存在 **或** `/vendor/etc/ngp/emulators` 目录不存在 → 极简。
2. `_APPS7` 极简时缩成 `com.mixplorer com.aurora.store`。**这条必须改**：原判据 7 个包，极简镜像永远装不全 → 每次开机删 `/data/setupcompleted` 重跑 setup.sh。
3. ⑫b 的 4 条 `install_emu`（NetherSX2 / Azahar / ARMSX2 / Vita3K+）整段跳过。⑧ RA 中文、⑨ azahar bind、⑬ 固件播种本来就靠存在性判断，载荷删掉后自动跳过。

## 两个必须记住的坑

**坑 1：不能拿仓库 HEAD 的 fixup 覆盖镜像里那份。** 仓库 `device/ngp45ht/ime/ngp-fixup.sh` 是
59497 B，v43r4 镜像里是 58213 B（md5 `2e1c424f7ea1cf61c10f28b8f9733e36`）。直接覆盖等于把
v43r4 之后的未知改动一起回退。所以 `patch_fixup.py` 先把镜像自带那份 dump 出来，
只做三处文本变换，锚点找不到就直接失败退出。

**坑 2：ext4 删文件不清数据块。** 只删 + `e2fsck` 的话，1.1 GB 载荷的字节还躺在镜像里：
xz 只小 22 KB（实测），付费的 DraStic APK 也能从镜像里刨出来。所以流程里加了 `zero_free.py`
按块位图清零已释放块 —— 清零后 xz 从 1.90 GiB 掉到 827 MiB。

配套注意：回写 p4/p5 时**不能**用「全零块 seek 跳过」的稀疏写法，那样空闲块会保留旧字节
（第一次就是这么翻车的：清零白做，差异只有 55 MB）。现在的写法是老实写零，写完再
`fallocate --dig-holes` 让文件系统自己挖洞，物理占用 2.4 GB。

**坑 3（r1 黑屏根因）：清零必须排在 fsck 之后，而且每写完一批都要再 fsck。**
`debugfs` 的 `rm` 会留下 2 个「在用却标空闲」的块（实测 `+6868 +80734`，base 本身干净）。
r1 的顺序是「删 → 写 apps.list → 清零 → fsck」，于是：

| 块 | 属主 | r1 里发生什么 |
| --- | --- | --- |
| 6868 | `/system/apex/com.android.adservices.apex` | 被 `debugfs write` 当成空闲块分配，写进了 apps.list 的数据 |
| 80734 | `/system/app/BasicDreams/oat/arm64/BasicDreams.odex` | 被 zero_free 清零 |

apex 二进制损坏 → apexd 校验失败 → 过 logo 后黑屏。r2 的正确顺序是
**删 → fsck → 断言位图干净 → 写 → fsck → 断言 → 清零 → fsck**，
并在收尾用 `chk_same_as_base` 与基线逐文件比 md5（脚本已内置，比对不过直接 `die`）。

## 用法

```bash
# 构建机（/home/liang），PYX 指向构建用的 python
export PYX=/home/liang/.workbuddy/binaries/python/versions/3.13.12/bin/python3

DRY=1 ./build_v44_minimal.sh          # 干跑：全流程在临时副本上，打印每个待删项体积
./build_v44_minimal.sh                # 出镜像（默认基线 v43r4，输出同目录 -v44-minimal）
```

脚本：拒绝覆盖已存在的输出、预检临时/输出空间（临时需 p4+p5 体积，输出需整镜像）、
改完必跑 `e2fsck`、最后做 md5 与存在性断言。

## 首次开机会变成什么样

| 项 | 极简版 |
| --- | --- |
| 开机向导 / 语言 / Wi-Fi | 不变（v43r4 的 SetupWizard 链路） |
| 桌面 | LANGOS（`com.retrofront`）不变 |
| 预装应用 | MiXplorer、Aurora Store、LANGOS、NGP 手柄拼音、JoystickLedPicker |
| `/sdcard/ROMs` | 空（不再解 210 个示例 ROM） |
| 首启耗时 / `/data` 占用 | 少解 ≈1.3 GB（RA 核心 + 示例 ROM + Vita3K 种子） |
| 点 LANGOS 卡片 | **无反应或黑屏**：没有任何回落模拟器（已知行为，要写进发布说明） |
| nano 模式 | 已移除：`gammaos-nano` / `nano_shaderc` / `nano_xmb` 资源全没了，3DS/NDS 的 nano 启动链不存在 |

## 玩家自装路径

1. Aurora Store 匿名登录 → 装 RetroArch（AArch64）、PPSSPP、DraStic、Flycast、M64Plus FZ。
2. RetroArch 启动一次后**重启**：`ngp-fixup.sh` ⑧ 段还在，会自动铺 `zh-CN.ttf` 并把语言设成简体中文。
3. 核心在 RA 内 `Online Updater → Core Downloader` 自选；非公开核心丢进
   `/storage/emulated/0/Android/data/com.retroarch.aarch64/files/cores/`。
4. PS2 / 3DS / Vita 侧载 APK（NetherSX2、官方 Azahar、ARMSX2、Vita3K+）。LANGOS 的「选择模拟器」
   只列本机已装的候选：≥2 个才弹框，1 个直接启动。

## 回滚

- 单机：`rm /vendor/etc/ngp/minimal` 只能解掉标记那一路判据，`emulators` 目录已物理删除，
  第二路判据仍成立（仍走极简）。真正回到会首装模拟器，只能重刷 v43r4。
- 代码：`minimal/` 独立于仓库主线，`git status` 干净，随时丢弃。

## 实测记录（2026-12-01，本机）

| 检查 | 结果 |
| --- | --- |
| 基线 sha256 | `94edc189…` 与官方 release 一致；解压 md5 `2d6e6ba708f90fa56973171d35bfaf97` |
| 镜像内 fixup 原文件 md5 | `2e1c424f7ea1cf61c10f28b8f9733e36`（与官方 SHA256SUMS 逐字节一致） |
| xz -t | 通过；`xz -dc | md5sum` = 裸镜像 md5 `2f10fc9ecf1fafec4df9bf5733cc84bb` |
| p4/p5 `e2fsck -fn` | 均 clean（`/: 6651/9504 文件`、`vendor: 1478/3920 文件`） |
| 镜像内 `ngp-fixup.sh` | `sh -n` 通过，含 `minimal image: emulator auto-install disabled` |
| 4 MiB 块级比对 | p4 278 块 + p5 65 块，**范围外 0**；GPT 与前 1 MiB 逐字节一致 |
| 与基线逐文件比对（r2） | `/system/{apex,framework,lib64,bin,priv-app}` 757 个 ≥32KB 文件、`/system/app` 33 个、vendor 528 个，**差异 0** |
| r2 哈希 | img md5 `2f10fc9e…` / sha256 `ee6263b8…`；xz md5 `69244489…` |
| 空间 | system 空闲 338→1378 MiB；vendor 112→312 MiB；xz 1.90 GiB→827 MiB |
| 残留扫描 | `/system/{app,bin,etc,lib64}`、`vendor/{etc/ngp,bin}` 内已无 retroarch/ppsspp/drastic/flycast/mupen/azahar/nano |

## 设备侧实测（2026-12-02，r2 刷卡开机，adb HH0ICSIFD3）

| 检查 | 结果 |
| --- | --- |
| `sys.boot_completed` / zygote | `1` / `running` |
| `adservices.apex` md5 | `a3bd9e42…`（与基线一致，r1 的 `2f2b90f6…` 已消失） |
| `ngp-fixup.sh` md5 / `/vendor/etc/ngp/minimal` | `c8493185…` / 存在 |
| `apps.list` 行数 | 2 |
| 已装模拟器包 | 0（`retroarch/ppsspp/drastic/flycast/mupen/aethersx2/armsx2/azahar/vita3k` 全无） |
| nano 组件 | `/system/bin/gammaos-nano`、`/system/etc/nano_xmb` 均不存在 |
| 预装应用 | MiXplorer、Aurora Store、LANGOS(`com.retrofront`)、手柄拼音、JoystickLedPicker |
| HOME | `cmd shortcut get-default-launcher` → `com.retrofront/com.retrofront.NativeActivity` |
| 界面 | 截图正常：LANGOS 17 个平台 + 安卓APP 11 个，焦点窗口 `com.retrofront`，无黑屏 |
| 空间 | `/system` 3.3G 用 1.9G、剩 1.3G；`/vendor` 574M 剩 313M；`/data` 首启自动扩到 52G |
| dmesg | `mmc.*(error|timeout|I/O)` 0 条 |
| 首启日志 `/data/ngp/welcome-status.log` | postwizard 完成，wizard 558s，`home -> com.retrofront/.NativeActivity` |
| ROM 来源 | 第二张 TF 卡（`/storage/EEROMS -> /storage/00000000-…-0001`），LANGOS 扫到 17 平台 |

两个已知/非故障项：

- `welcome-status.log` 里那行 `OK: 7/7 apps installed` 是**硬编码字样**（沿用 7 app 基线），实际判据是 `_APPS7` = 2 个包，两个都已装。
- 开机时 Wi-Fi 是关的（`cmd wifi status` → `Wifi is disabled`），Aurora Store 会报
  `Unable to resolve host 'auroraoss.com'`。自装模拟器前先连 Wi-Fi。

## 半极简（想留 RetroArch 的做法）

从 `DEL_SYS` 去掉 `RetroArch_aarch64.apk` / `retroarch.tar.zst` / `roms.tar.zst` 三行，`apps.list`
加回 `RetroArch|com.retroarch.aarch64|/system/etc/RetroArch_aarch64.apk||post_retroarch`，
`patch_fixup.py` 里 `minimal` 白名单加上 `com.retroarch.aarch64`。其余（4 个独立模拟器 + 3DS/NDS 壳 + nano）照样全删。
