# nx2android on Mali GPUs: black-screen fix (Tears of the Kingdom)

**English summary.** On a Mali GPU (Xiaomi XRING O3, Mali-G2-Ultra-NX MC16, driver r56p0, Android 17), Tears of the Kingdom built with nx2android v0.5.0 had sound, menus and input but no game picture. Cause: the game uses the GL depth convention (clip z in [-w, w]); Mali has no `VK_EXT_depth_clip_control`, and the Android path leaves z as is in that case, so Vulkan clips everything with z < 0, including the final full-screen composite quad. Fix: when the device lacks depth clip control and the draw uses the GL convention, the last vertex stage gets a SPIR-V variant that writes `gl_Position.z = (z + w) / 2` (what the iOS/Metal path already does in `dmsh_build.py vs_depth`). Adreno devices are unaffected. Tested on the tablet: the picture is back. `DM_VK_Z_REMAP=0` turns it off for A/B tests.

---

## 问题

在小米平板（玄戒 O3，Mali-G2-Ultra-NX MC16，驱动 r56p0，Android 17）上，用 nx2android v0.5.0 移植塞尔达传说：王国之泪（0100F2C0115B6000）：

- 有声音，有菜单，摇杆能操作；
- **没有游戏画面**，全黑。

## 排查过程

1. **看日志**：GPU 在正常工作，约 60 fps、每帧 GPU 约 6 ms，没有被跳过的绘制。所以不是没画，而是画了没显示出来。
2. **通道截图**（`DM_VK_PASSDUMP`）：中间 1280x720 的 HDR 通道有画面；最后一个 1920x1080 的窗口通道全是 0。问题出在最后"把画面合成到窗口"这一步。
3. **追踪最后那次绘制**（`DM_VK_TRACE_SIZE=1920x1080:43#300`）：纹理绑定、混合、写入掩码、视口都正常，采样的就是那张有画面的 HDR 图。
4. **排除其他可能**：关闭面剔除、关闭零拷贝都无效。
5. **找到原因**：日志里有 `[nvn] depth mode near=-w (GL)` 和 `device has no VK_EXT_depth_clip_control`。游戏用的是 OpenGL 的深度约定，裁剪空间 z ∈ [-w, w]；Vulkan 只保留 z ∈ [0, w]。Adreno 有 `VK_EXT_depth_clip_control` 扩展，可以直接接受 GL 约定；Mali 没有。而源码 `gfx_vk_exec_draws.inc` 里对这种情况写的是 `/* GL depth convention without clip control: left as is (rare) */`，也就是不做处理。结果所有 z < 0 的几何体都被裁掉，最后那个全屏合成四边形正好在这个范围里，所以屏幕全黑。
6. **参考 iOS 版**：Metal 同样没有这个扩展，iOS 路径在 `dmsh_build.py vs_depth` 里做了 z' = z/2 + w/2；Android 的 SPIR-V 路径缺了这一步。

## 修复

在光栅化前的最后一个顶点阶段（顶点着色器；有几何着色器时改在几何着色器里），生成一个着色器变体，写入：

```
gl_Position.z = (gl_Position.z + gl_Position.w) * 0.5
```

只在"设备没有 depth_clip_control，且这次绘制用 GL 深度约定"时启用，所以 Adreno 设备行为不变。

| 文件 | 改动 |
|---|---|
| `nxnative/dm/android/gfx_vk_shader.c` | 新增 `spv_z_remap()`：在 SPIR-V 里找到 Position 输出，在每个 OpReturn（几何着色器是每个 OpEmitVertex）之前插入 z 重映射 |
| `nxnative/dm/android/gfx_vk_exec_pipelines.inc` | 判断哪一个是最后的顶点阶段，给它传入重映射标志 |
| `nxnative/dm/settings.tsv` | 登记新开关 `DM_VK_Z_REMAP`（默认 1；设为 0 关闭，用于对比测试） |

完整改动见 [`mali-z-remap.patch`](mali-z-remap.patch)，改好的完整文件在 [`patched/`](patched/)。

### 验证

- 用 NDK r27c 和项目自带的 `build.py --release` 完整编译通过（197 个源文件，0 错误，0 警告）。
- 用 `spirv-val` 校验改写后的 SPIR-V，三种情况都通过：gl_PerVertex 块、直接修饰的 Position 变量、几何着色器。
- **平板实测：画面恢复**，操作流畅。日志里能看到：

  ```
  [vk] depth: GL-convention z remapped in the last vertex stage ... (VK_EXT_depth_clip_control no)
  [vk] shader ...: variant for bindings ... z remap 1
  ```

## 安装（Windows）

前提：已经用 nx2android v0.5.0 把游戏装到平板上，nx2android 解压在 `E:\nx2android`（不是的话加 `-Root '你的路径'`）。

1. 下载本仓库（绿色 Code 按钮 → Download ZIP），解压。
2. 平板用 USB 连上电脑，在解压出的文件夹里打开 PowerShell，运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install-fix.ps1
   ```

脚本会先核对 3 个原文件的 SHA-256（必须是 v0.5.0 原版，否则什么都不改），备份原文件（加 `.before-mali-fix` 后缀），换上补丁，然后用 `nx2android.exe -m porter host` 重新编译并安装。游戏数据和存档都保留。

撤销：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-fix.ps1 -Undo
```

> 注意：脚本第 3 步会把平板上的 `env.txt` 恢复成 `env.txt.before-depth` 的内容（那是我排查时留的备份）。如果你的平板上没有这个文件，这一步会自动跳过。

## 还没解决的问题

修复后画面能显示，但在 Mali 上还有：

- **部分地面缺失**，显示成一片纯绿色。通道截图显示这些地面根本没写进深度缓冲，也就是那几次绘制在 Mali 上没出图；日志里没有被跳过的绘制。试过 `DM_VK_SLOT0_FILL=1`、`DM_VK_X_PRUNE_COLOR=0`、`DM_VK_RP=0`、`DM_VK_QUIRK_VB_REBIND=1`、`DM_VK_X_NOBC=1`，都无效。怀疑方向：Mali 驱动不支持 `supportsNonZeroFirstInstance`（日志里有一条红字），按实例步进的顶点数据从非 0 实例开始时会读错。
- **画质偏低**：掌机模式内部渲染约 1066x600，再超分到 3408x1917。可以在暂停菜单开主机模式，或调高锐化。
- **性能**：约 20–30 fps。

## 说明

- 这里只包含 nx2android 源码的补丁，不包含任何游戏文件。
- nx2android 使用 MIT 许可证，版权归原作者所有。
