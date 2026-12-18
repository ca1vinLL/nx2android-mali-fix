# nx2android on Mali GPUs: black-screen fix

**English summary.** On Mali GPUs, games ported with [nx2android](https://github.com/shirai91/nx2android) v0.5.0 can have sound, menus and input but a black (or partly missing) picture. Cause: a game that uses the GL depth convention (clip z in [-w, w]) relies on `VK_EXT_depth_clip_control`; Mali drivers do not have it, and the Android path then leaves z as is, so Vulkan clips everything with z < 0, often including the final full-screen composite. Fix: on a device without depth clip control, for draws in the GL convention, the last vertex stage gets a SPIR-V variant that writes `gl_Position.z = (z + w) / 2` (what the iOS/Metal path already does in `dmsh_build.py vs_depth`). The change is in the shared runtime (`libdmhost.so`), so it works for every game, not one title; devices with the extension (Adreno) are unaffected. Tested with The Legend of Zelda: Tears of the Kingdom on a Xiaomi XRING O3 (Mali-G2-Ultra): the picture is back. `DM_VK_Z_REMAP=0` turns it off. Upstream issue: shirai91/nx2android#835.

---

## 这个修复解决什么问题

在 **Mali GPU** 的安卓设备上（例如小米玄戒 O3、天玑、Exynos 等采用 Mali 的芯片），用 nx2android v0.5.0 移植的游戏可能出现：

- 有声音、有菜单、摇杆或按键能操作；
- **游戏画面全黑**，或者大部分 3D 画面不显示。

原因不在某一个游戏，而在 nx2android 共用的 Vulkan 运行库：

- 有的游戏用 OpenGL 的深度约定（裁剪空间 z ∈ [-w, w]），Vulkan 默认只保留 z ∈ [0, w]。
- nx2android 平时靠 `VK_EXT_depth_clip_control` 扩展让 Vulkan 接受 GL 约定。**Adreno（骁龙）有这个扩展，Mali 驱动没有。**
- 没有这个扩展时，源码里写的是 `/* GL depth convention without clip control: left as is (rare) */`，也就是不做处理。结果 z < 0 的几何体全被裁掉，常常包括最后把画面合成到屏幕上的那个全屏四边形，于是整屏发黑。

这个修复改的是所有游戏共用的 `libdmhost.so`，**不针对某一个游戏**。

## 你的游戏是否需要

在出问题的游戏的日志（`/sdcard/Android/data/<包名>/files/log.txt`）里找这两行：

```
[nvn] depth mode near=-w (GL)
[vk] device has no VK_EXT_depth_clip_control
```

- **两行都有**：这个游戏在你的设备上会被这个问题影响，修复对它有用。
- **第一行是 `depth mode near=0 (as D3D / Metal)`，或者根本没有 depth mode 这一行**：游戏用的是 0 到 1 的深度约定，不受这个问题影响；黑屏是别的原因。
- **没有第二行**（例如骁龙设备）：不需要这个修复，装了也不会生效。

哪些游戏用 GL 约定，由游戏自己决定，源码里没有清单，只能看日志。

## 修复方法

在光栅化前的最后一个顶点阶段（顶点着色器；有几何着色器时改在几何着色器里），生成一个着色器变体，写入：

```
gl_Position.z = (gl_Position.z + gl_Position.w) * 0.5
```

只在"设备没有 depth_clip_control，且这次绘制用 GL 深度约定"时启用。iOS 版（Metal 同样没有这个扩展）在 `dmsh_build.py vs_depth` 里做的是同样的换算，Android 版缺了这一步。

| 文件 | 改动 |
|---|---|
| `nxnative/dm/android/gfx_vk_shader.c` | 新增 `spv_z_remap()`：在 SPIR-V 里找到 Position 输出，在每个 OpReturn（几何着色器是每个 OpEmitVertex）之前插入 z 重映射 |
| `nxnative/dm/android/gfx_vk_exec_pipelines.inc` | 判断哪一个是最后的顶点阶段，给它传入重映射标志 |
| `nxnative/dm/settings.tsv` | 登记新开关 `DM_VK_Z_REMAP`（默认 1；在游戏的 `env.txt` 里写 `DM_VK_Z_REMAP=0` 可关闭，用于对比） |

完整改动见 [`mali-z-remap.patch`](mali-z-remap.patch)，改好的完整文件在 [`patched/`](patched/)。

## 安装（Windows）

> 游戏还没装到设备上，或者 nx2android 的 **Install on device** 按钮变灰、安装失败：先看 [手动安装.md](手动安装.md)，里面有命令行安装方法和设备连接的排查步骤。

前提：

- 用的是 nx2android **v0.5.0**（脚本会核对源码文件的 SHA-256，版本不对就什么都不改）；
- 游戏已经用它装到设备上，设备用 USB 连着电脑并开了 USB 调试。

步骤：

1. 从 [Releases](https://github.com/ca1vinLL/nx2android-mali-fix/releases) 下载 Windows 安装包并解压。
2. 查一下游戏的包名（都以 `org.nx2a.` 开头）：

   ```powershell
   & "$env:APPDATA\nx2android\toolchains\platform-tools\adb.exe" shell pm list packages nx2a
   ```

3. 在解压出的文件夹里打开 PowerShell，运行（把包名换成你的游戏）：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install-fix.ps1 -Package 'org.nx2a.你的游戏'
   ```

   nx2android 不在 `E:\nx2android` 时，加上 `-Root '你的路径'`。

脚本会：

1. 核对 3 个源码文件，备份原文件（加 `.before-mali-fix` 后缀），换上补丁；
2. 用 `nx2android.exe -m porter host` 为这个游戏重新编译 `libdmhost.so` 并装到已安装的应用上，游戏数据和存档都保留；
3. 启动游戏，60 秒后把日志拉到桌面（`<包名>-fix-log.txt`），并列出和深度相关的日志行。

日志里出现下面这行，说明修复在工作：

```
[vk] depth: GL-convention z remapped in the last vertex stage ... (VK_EXT_depth_clip_control no)
```

**多个游戏**：源码只需要改一次。给其他游戏装时，同样运行上面的命令，换个包名就行，脚本会显示 `already patched`，然后为那个游戏重新构建。

**撤销**：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-fix.ps1 -Package 'org.nx2a.你的游戏' -Undo
```

撤销会把共用的源码恢复原样，并重新构建你指定的那个游戏。其他已经装了修复的游戏，需要各自再运行一次 `-Undo`（或 `nx2android.exe -m porter host --package <包名>`）才会恢复。

## 测试案例：塞尔达传说 王国之泪

- 设备：小米平板，玄戒 O3，Mali-G2-Ultra-NX MC16，驱动 r56p0，Android 17
- 游戏：The Legend of Zelda: Tears of the Kingdom（0100F2C0115B6000）

排查过程：

1. **看日志**：GPU 在正常工作，约 60 fps、每帧 GPU 约 6 ms，没有被跳过的绘制。不是没画，而是画了没显示。
2. **通道截图**（`DM_VK_PASSDUMP`）：中间 1280x720 的 HDR 通道有画面；最后一个 1920x1080 的窗口通道全是 0。
3. **追踪最后那次绘制**（`DM_VK_TRACE_SIZE=1920x1080:43#300`）：纹理、混合、写入掩码、视口都正常，采样的就是有画面的那张图。
4. **排除其他可能**：关闭面剔除、关闭零拷贝都无效。
5. **定位原因**：日志里同时有 `depth mode near=-w (GL)` 和 `device has no VK_EXT_depth_clip_control`，最后那个合成四边形的 z 落在被裁掉的范围里。

验证：

- 用 NDK r27c 和项目自带的 `build.py --release` 完整编译通过（197 个源文件，0 错误，0 警告）；
- 用 `spirv-val` 校验改写后的 SPIR-V：gl_PerVertex 块、直接修饰的 Position 变量、几何着色器三种情况都通过；
- **平板实测：画面恢复。**

修复后这款游戏在 Mali 上仍有的问题（和这个修复无关）：

- **部分地面缺失**，显示成纯绿色。通道截图显示这些地面根本没写进深度缓冲，日志里也没有被跳过的绘制。试过 `DM_VK_SLOT0_FILL=1`、`DM_VK_X_PRUNE_COLOR=0`、`DM_VK_RP=0`、`DM_VK_QUIRK_VB_REBIND=1`、`DM_VK_X_NOBC=1`，都无效。怀疑和 Mali 驱动不支持 `supportsNonZeroFirstInstance` 有关（日志里有一条红字）。
- 画质偏低（掌机模式内部约 1066x600，超分到 3408x1917），帧数约 20–30 fps。

## 局限

- 只适用于 nx2android **v0.5.0**。作者出新版后，脚本的哈希校验会拒绝安装；希望修复能通过 [Issue #835](https://github.com/shirai91/nx2android/issues/835) 合进正式版。
- 只解决"GL 深度约定在没有 depth_clip_control 的设备上被裁掉"这一个问题。Mali 上其他兼容性问题不在这个修复的范围里。
- 目前只在王国之泪上实测过。如果你在别的游戏上试了（有效或无效），欢迎在本仓库开 Issue 告诉我，附上设备型号和日志里那两行。

## 说明

- 本仓库只包含 nx2android 源码的补丁，不包含任何游戏文件。
- nx2android 使用 MIT 许可证，版权归原作者所有。
