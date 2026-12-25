# Phoenix shader guide

All paths under `dist/` refer to [local builds](BUILD.md).

## SkyCube water demo 1.2

Build the optional demo packs locally using [BUILD.md](BUILD.md). Keep the existing Phoenix framework installed. Select one Water-Demo-iOS-Shadows pack in Global Resources and restart after switching. Both variants use the Windows CB projected reflection lookup, normal-based SkyCube lighting and a 16-cell-per-block foam grid. Foam advances at 4.8 ticks per second in shallow water up to 0.9 blocks of linear depth. ON and OFF select the initial terrain shadow setting in memory. The panel can still change it during play.

Look across open water and rotate through a full turn. Check that the horizon stays continuous across cube faces. In CustomBuffers.log look for `SkyCube 9` and `SkyCube check`. The latter compares adjacent edge texels on all 12 seams after the second successful capture, using a mip up to 64 pixels wide. Large differences can also come from bright objects at an edge.

## Check both effects on iOS

1. Activate only `dist/CustomBuffers-Water.mcpack` under Global Resources and fully restart. Look at a sunlit pillar beside a lake. Check for water reflections and a shadow at the base of the pillar.
2. Tap the half-disc in the top left. Toggle Shadows off and on while watching the water. With Day cycle off, compare headings of 90 and 270 degrees. The shadow should switch sides and the water should keep reflecting.
3. In Documents, check CustomBuffers.log for `Shared Metal hooks buffers=1` with `shadows=1` and a scene capture with color and depth. Check DynamicShadows.log for a terrain pipeline with `receiver=1` and `Shadow map encoded`. Submission alone cannot verify visible shadows.
4. To isolate sky reflections, switch to the SkyWater pack alone and restart. The shared hooks should report `sky=1`.

The Hynis-style loader detects buffer inputs at launch. Shadows can run without a buffer pack. Both INI files are created in Documents if missing. The panel controls shadows independently. See [shadow settings](DynamicShadowsIOS/README.md) and [MIT license](DynamicShadowsIOS/LICENSE). The subdirectory build is for standalone shadow development only.

Game passes and resumed captures share shadow tracking. Cube faces, flip passes and shadow maps bypass the game encoder wrappers. Terrain that uses reserved shadow bindings or the demo water inputs skips shadow injection. Custom shader packs may replace the terrain interface and need separate testing.

## Automatic texture repair

Use the original shader pack and fully restart Minecraft. Disable earlier test copies. Phoenix inspects RenderDragon v26 materials loaded through its pack loader, including selected subpacks. It checks Metal vertex and fragment texture indices against the material header, sampler declarations and direct texture reads. If all bindings for a shader are clear and the texture records are zeroed, Phoenix corrects them in a temporary stream. It leaves the installed files and other platforms untouched. Check CustomBuffers.log for `Automatic texture repair` and the material filename.

Supported custom terrain receivers keep their original draw and blend shadows at matching depth. This adds a draw for each receiving batch and needs a depth attachment. DynamicShadows.log reports `Original terrain + depth-matched shadows`. Texture repair runs independently of receiver support. Missing assets, unsupported material formats and arbitrary shader logic require separate diagnosis.

Use one terrain pack at a time. For IZH RD 0.5 Mod compatibility (expm), set Sun path tilt to 35 degrees. Phoenix uses texture 14 when caustics occupy 15. Project Stasis 2.0.0 iOS uses packed lighting coordinates.

Newb Classic 16.57, NXH 15.24 and NXS 3.0 use vertex textures. Phoenix uses the chunk model transform for their shadow map and reads lighting from the vertex outputs. Look for model=1 on a Receiver line in Documents/DynamicShadows.log, then Shadow map encoded. Screen-buffer passes stay excluded. Shadows use the undeformed mesh, so moving foliage can diverge from its shadow. These layouts passed offline checks only.

Look in Documents/DynamicShadows.log for Receiver world=8 texture=14 (IZH) or Receiver world=10 texture=15 (Stasis), Terrain texture slot 1 and Shadow map encoded. An absent or tiny texture may indicate an atlas binding problem. A pipeline match alone does not establish correct rendering. Device testing is pending.

## SkyCube and camera planes

The new features need a material that requests them. For a first test, activate dist/CustomBuffers-SkyWater.mcpack alone, fully restart Minecraft 1.26.71 and use standard graphics. Look across a lake at sunrise or sunset and turn the camera. This test reflects sky layers only. Trees and terrain require a different reflection source. The original NXH 15.24 pack does not request the new inputs.

The demo colors water orange while a 1x1 placeholder cube is bound. Pink indicates invalid planes or a mismatch between vertex and fragment values. Check Documents/CustomBuffers.log after entering a world. Look for SkyCube captured 6 faces, SkyCube 9 and a NearFar line with projection=1. A line with projection=0 indicates fallback distances. Initial draws can precede a usable sky or projection.

| Material input | Behavior |
| --- | --- |
| s_SkyCube | Fragment texturecube at the reflected slot. Sample with a world-space direction. The demo uses slot 9. |
| CB_SkyFace | Only cube captures receive (face, size, 0, 0). For the camera, supply a default with y = 0 in the material. Test both x >= 0 and y > 0.5. |
| SkyCubeResolution | A readable material constant can request an integer face size of 8 to 1024 pixels through x. Default 64. |
| NearFar | Vertex or fragment float4. The first two values give the near and far distances in blocks. |
| NearPlane and FarPlane | Separate uniforms expose the respective distance in x. |

Like the Windows implementation, the camera calculation solves depth endpoints 0 and 1 and sorts them. It reads a reflected column-major u_proj in a CPU-readable bound buffer. If unavailable it reuses a valid projection from the same encoder or command buffer, then falls back to 0.05 and 512. The loader patches temporary copies of shared uniform blocks and supports direct Metal float bindings. Private mixed uniform buffers cannot be patched on the CPU.

Phoenix v1 keeps the visible sky on Minecraft's original constant buffers. It compiles a separate vertex function for stock cubemap captures. The six faces use their own reflected layout, and a failed capture leaves the camera pipeline intact.

For the stock Sky, Stars, SunMoon and Clouds shaders, the loader identifies vertex source from the installed game and uses its world position for cube projection. Custom skies need CB_SkyFace and a face-aware projection. For a normalized quad coordinate (x,y) with +Y up, use the following rays in face order and normalize after interpolation.

~~~text
+X  ( 1, y,-x)     -X  (-1, y, x)
+Y  ( x, 1,-y)     -Y  ( x,-1, y)
+Z  ( x, y, 1)     -Z  (-x, y,-1)
~~~

Metal uses six RGBA16Float faces with an RGBA8 fallback. The first eligible draw clears the faces and later layers in the same command buffer reuse them. Mips are generated before sampling or at the end of the encoder. Updates are spaced by eight drawable acquisitions, falling back to sky-bearing command buffers before the first drawable. Other command buffers use the last completed cube. A custom sky that samples a scene texture itself is excluded from replay to avoid feedback.

## Orientation settings

Minecraft creates Documents/CustomBuffers11.ini on launch if missing. In Files, open On My iPhone or On My iPad, then Minecraft. Edit the existing file or copy in the provided example. Fully quit Minecraft and reopen it after changing settings.

~~~ini
[ScreenBuffer]
FlipY=1
~~~

| FlipY | Screen color |
| --- | --- |
| 0 | Native Metal orientation |
| 1 | Automatic, the Windows default. Flip when the active fragment shader reads screen color without scene depth, SkyCube, NearFar, NearPlane or FarPlane |
| 2 | Flip every captured screen color texture |

Depth always retains its native orientation. Automatic mode uses active fragment bindings and reflected buffer members. The original NXH 15.24 screen-only shader should select flip 1. Disable the old NXH-15.24-iOS-Y pack to avoid a second flip.

## Capture and troubleshooting

The loader indexes unpacked global resource packs on startup. The first requesting draw captures the active viewport. The encoder caches the native and flipped copies separately and resets both along with depth when the viewport moves or changes size. A missing, invalid, or multiple viewport selection uses the full target. Color and depth use matching crops, with linear and point filtering respectively for recognized dynamic samplers. The library restores game bindings after each draw. Sky capture adds a face projection to recognized stock sky vertex sources in memory.

Check Documents/CustomBuffers.log for the selected mode, pipeline slots and captured dimensions. The first logged capture for each crop and flip combination reports the actual result. A failed flip falls back to native color. Unsupported targets can use 1x1 placeholders. Try standard graphics with anti-aliasing off if depth or scene capture fails. MSAA depth resolve currently supports Depth32Float. Metal runtime and gameplay require testing on an iOS device.
