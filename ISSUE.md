**Title:** Mali (no VK_EXT_depth_clip_control): black screen in Tears of the Kingdom, GL-convention z is not remapped — fix attached

**Device:** Xiaomi Pad (XRING O3), Mali-G2-Ultra-NX MC16, driver r56p0 (v1.r56p0-15bet0), Vulkan 1.4, Android 17
**nx2android:** v0.5.0, Tears of the Kingdom (0100F2C0115B6000)

### Symptom
Sound, menus and input work, but the game picture is black.

### Cause
The game sets the GL depth mode (`[nvn] depth mode near=-w (GL)`), and the log shows `device has no VK_EXT_depth_clip_control`. In `gfx_vk_exec_draws.inc` that case is `/* GL depth convention without clip control: left as is (rare) */`, so Vulkan clips everything with z < 0. That includes the final 1280x720 → window composite quad, so the 1920x1080 window target stays all zeros (pass dumps: the HDR passes have the picture, the last pass is empty; the trace of that draw shows correct textures, blend and write mask).

The iOS path already handles this (Metal has no clip control either): `dmsh_build.py vs_depth` writes z' = z/2 + w/2. The Android SPIR-V path does not.

### Fix
A shader variant for the last vertex stage (the VS, or the GS when there is one and it is not split) that writes `gl_Position.z = (z + w) * 0.5` before each OpReturn (OpEmitVertex / OpEmitStreamVertex in a GS). It is used only when the device lacks depth clip control and the pipeline has `clip_neg1`, so Adreno is unchanged. `DM_VK_Z_REMAP=0` turns it off.

- `android/gfx_vk_shader.c`: `spv_z_remap()`; requested by bit 6 of `vk_shader_module`'s fd argument, part of the variant key
- `android/gfx_vk_exec_pipelines.inc`: picks the last vertex stage in `build_pipeline`
- `settings.tsv`: `DM_VK_Z_REMAP`

Built with NDK r27c (`build.py --release`, 0 warnings); the rewritten SPIR-V passes `spirv-val` for a gl_PerVertex block, a directly decorated Position and a geometry shader. **Tested on the device: the picture is back.**

Patch and full files: https://github.com/ca1vinLL/nx2android-mali-fix

### Still open on this Mali device
Some ground surfaces are missing (filled by the fog/ambient colour): in a depth dump they are not in the depth buffer at all, and no draws are skipped. `DM_VK_SLOT0_FILL=1`, `DM_VK_X_PRUNE_COLOR=0`, `DM_VK_RP=0`, `DM_VK_QUIRK_VB_REBIND=1` and `DM_VK_X_NOBC=1` do not change it. The device reports the vertex attribute divisor without `supportsNonZeroFirstInstance`, which may be related.

Side note: `DM_VK_TRACE_FRAME` set from `env.txt` at start is used up by the first submission (before any matching pass), so it never traces in a release build.
