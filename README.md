# Phoenix for Minecraft Bedrock on iOS

Phoenix combines Custom Buffers 3.7 and Dynamic Shadows Preview 7 in a Metal library available as a framework or dylib. Terrain shadows work with vanilla graphics. Compatible resource packs can also sample screen color, scene depth, sky reflections and camera distances.

## Install Phoenix

Back up your worlds and extract `Phoenix-v1-iOS.zip`. Start with your own clean Minecraft 1.26.71 IPA. **Install only one format.** Do not combine Phoenix with standalone CustomBuffers or DynamicShadows libraries.

### Framework

1. Use your injector to embed the entire `Phoenix.framework` folder in the app's `Frameworks` directory.
2. Add the load command `@rpath/Phoenix.framework/Phoenix`. Keep `@executable_path/Frameworks` in the app's runpath search paths.

### Dylib

1. Place `Phoenix.dylib` in the app's `Frameworks` directory. If you downloaded `Phoenix-v1.dylib` separately, rename it to `Phoenix.dylib` first.
2. Use your injector to add the load command `@executable_path/Frameworks/Phoenix.dylib`.

### Sign and install

Sign the embedded libraries and the app for your device, then install the signed IPA. Use standard graphics in Minecraft.

You can also [build and package both formats on Windows](BUILD.md).

## Settings

Tap the half-disc in the top left to open the shadow settings. Adjust quality, lighting and color, then tap **Apply & save** to keep your changes.

Phoenix creates `DynamicShadows.ini` and `CustomBuffers11.ini` in Minecraft’s Documents folder. In Files, look under **On My iPhone** or **On My iPad** → **Minecraft**. Fully restart after editing files or switching Global Resources. Enable one terrain shader pack at a time.

See [touch controls](DynamicShadowsIOS/README.md#touch-controls) and the [shader guide](SHADERS.md) for texture repair, screen orientation and Metal inputs.

For more documentation on shader buffers, see the Windows projects [Custom Buffers](https://github.com/xLynxiummcx/Custom-Buffers-For-Windows) and [Dynamic Shadows](https://github.com/xLynxiummcx/Dynamic-Shadows-For-Windows).

## Update or uninstall

Rebuild from your clean IPA with the new framework or dylib to update. To uninstall, restore the original app. Back up worlds before replacing or removing an installation.

## Project and license

Phoenix builds on the work of these projects.

- [Dynamic Shadows](https://github.com/fairytail-s/Dynamic-Shadows) by fairytail-s provides the original terrain shadow implementation.
- [custombuffer](https://github.com/fairytail-s/custombuffer) by fairytail-s is the original Custom Buffers project.
- [HynisLoader](https://github.com/HynisDev/HynisLoader) by congcq is the basis for Phoenix’s resource pack loader.

See the [GPLv3 license](LICENSE), [Dynamic Shadows MIT license](DynamicShadowsIOS/LICENSE) and [fishhook notices](fishhook.c). Phoenix is an unofficial project.
