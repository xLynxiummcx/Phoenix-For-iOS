# Dynamic Shadows for iOS

This experimental Metal port targets Minecraft Bedrock 1.26.71 in standard graphics mode on arm64. It builds independently of CustomBuffers.dylib. Use the stock terrain material for the first test.

## Install and check

1. Add dist/DynamicShadows.dylib to the app's Frameworks directory with a dylib injector that adds the load command for @executable_path/Frameworks/DynamicShadows.dylib. Sign the library and app for your device. The build's ad hoc signature alone does not provision a device.
2. Launch Minecraft and enter a world. Check Documents/DynamicShadows.log for “Metal hooks installed”, “Terrain pipeline ready” and “Shadow map encoded”. The last entry confirms draw submission only.
3. Test a pillar on flat ground outdoors. To isolate the lighting direction, set day_cycle=0 in Documents/DynamicShadows.ini, fully restart and compare azimuth=90 with azimuth=270. Switch Shadows off to stop shadow rendering immediately. The panel remains available.

## Touch controls

Tap the half-disc button in the top-left safe area. The panel opens over the game and leaves the surrounding controls accessible. Swipe vertically in the settings area on smaller screens. Tap × to collapse the panel. Pending edits remain available when you reopen it during the same session.

- Quality controls shadows, presets, resolution, distance, softness and depth bias. The iOS presets use 512, 1024, 1536 and 2048 pixel maps with distances of 32, 48, 72 and 96 blocks.
- Lighting changes the day cycle, moon shadows, heading, fixed elevation and path tilt.
- Color controls darkness and RGB tint. Fading controls distance, nearby light, caves and fog.
- GUI previews size, opacity, corner and edge gap. Tap Position to cycle corners. The panel occupies at most 42% of the safe area.

All tabs preview changes immediately in Preview 6. Moving Elevation turns off Day cycle so the fixed angle is visible. Apply & save writes Documents/DynamicShadows.ini for the next launch. If the title reports No shadow receiver, the map was encoded but no visible terrain draw sampled it. Reset on the GUI tab restores just the interface defaults. Reset on another tab restores all defaults. Tap Apply & save to confirm. The log entry Dynamic Shadows panel attached confirms the overlay was added to a window.

## Rendering and limitations

The port uses the stock Metal shader source and synchronous pipeline creation path. Preview 7 replays direct and indirect terrain draws. Depth-only passes are a fallback until color terrain is available. This avoids casting from water or occlusion proxies in a depth pass. Terrain passes on the same queue accumulate across sequential command buffers until the next Metal drawable. If a stationary frame loses most of its solid draws or all of its foliage draws, the renderer can reuse the older map for one frame, up to 100 ms. Frame numbers and held=1 in the log identify these cases.

Terrain uses a continuous weighted filter with nine taps at default softness and up to 25 with softer shadows. Solid block walls facing away from the sun receive ambient shade. Cutout foliage stays two-sided. For a visual check, turn Day cycle off, set Elevation to 38 and switch Heading between 90 and 270. The shaded side of a pillar should switch. Stand still and watch the contact edge at its base. When model translations are readable, sampling compensates for camera movement across section boundaries. Maps older than 350 ms are discarded. The first 32 recorded passes log solid, cutout, depth-only and missing stream counts. An append value of 1 means the pass retained earlier casters. The renderer snaps the projection to texels and fades shadows near the map boundary, in fog, underground and near local light sources.

Only submitted chunks cast. Missing offscreen casters, solid cutout silhouettes, delayed updates and incomplete shadows when terrain is split across different queues or drawables are possible. Entities, translucent materials, precompiled shader libraries, custom packs and Vibrant Visuals are outside the tested source interface. The receiver restores fragment texture 15 and buffer 29 after each draw. The caster uses vertex buffer 8.

### Sun tracking in Preview 4

Leave day_cycle=1 to follow the sky. Compare a pillar at /time set 2000 and /time set 10000. Check Documents/DynamicShadows.log for the active source.

1. Clock layout reports a candidate. Clock followed by a phase reports a successful read. The renderer checks vertex and fragment buffer zero for BUILTIN_MinecraftTimeOfDay, GameTimeOfDay, MinecraftTimeOfDay and TimeOfDay. It also checks matching bgfx v5 Metal records from the app and unpacked resource packs, then looks for unnamed turn-to-radian calculations. It reads shared values directly and copies private values after the pass. Clocks are turns measured from noon. Newb Classic detection uses slots 23 and 24 with additional shader markers and applies separate day/night rotations.
2. After half a second without a valid clock the renderer uses recent SunMoon geometry. SunMoon direction reports a successful sample. The stock path reads the world-space quad normal. The projected path reconstructs the center ray with the sky matrix or a readable terrain camera in the same command buffer. Moon tiles reverse the ray.
3. After three seconds without usable geometry, the renderer falls back to the terrain light uniform, then fixed azimuth and elevation. Use day_cycle=0 to force fixed lighting.

This build reads shader data only. It has no game tick hook or pack loader. Reading a custom pack clock does not guarantee its terrain can receive shadows. Inference, pack-specific layouts, Metal compilation and gameplay need testing on iOS. The stock material has no named clock.

## Rebuild from the parent workspace

~~~powershell
./DynamicShadowsIOS/build.ps1
.venv/Scripts/python DynamicShadowsIOS/verify.py dist/CustomBuffers-1.26.71-v2.ipa dist/NXH-15.24-iOS-Y.mcpack
~~~

The script uses the parent Zig installation, iPhoneOS16.5 SDK and cached rcodesign. The optional second argument checks the NXH pack. Omit both arguments for binary checks alone. The shader checks validate source patterns without compiling Metal.

Based on the MIT-licensed Windows Dynamic Shadows project. See LICENSE.
