# Phoenix v1 for iOS and iPadOS

For Minecraft Bedrock 1.26.71 on arm64 devices using standard graphics.

Phoenix combines Dynamic Shadows and Custom Buffers. It supports terrain shadows, screen color, scene depth and sky reflections with compatible resource packs.

## Install

The ZIP includes both formats.

Back up your worlds and extract `Phoenix-v1-iOS.zip`. Start with your own clean Minecraft 1.26.71 IPA. **Install only one format.** Do not combine Phoenix with standalone CustomBuffers or DynamicShadows libraries.

### Framework

1. Use your injector to embed the entire `Phoenix.framework` folder in the app's `Frameworks` directory.
2. Add the load command `@rpath/Phoenix.framework/Phoenix`. Keep `@executable_path/Frameworks` in the app's runpath search paths.

### Dylib

1. Place `Phoenix.dylib` in the app's `Frameworks` directory. If you downloaded `Phoenix-v1.dylib` separately, rename it to `Phoenix.dylib` first.
2. Use your injector to add the load command `@executable_path/Frameworks/Phoenix.dylib`.

### Sign and install

Sign the embedded libraries and the app for your device, then install the signed IPA. Use standard graphics in Minecraft.

## Shader compatibility

Some custom terrain shaders may lack shadow support. Water reflections require a compatible shader pack.

For more documentation on shader buffers, see the Windows projects [Custom Buffers](https://github.com/xLynxiummcx/Custom-Buffers-For-Windows) and [Dynamic Shadows](https://github.com/xLynxiummcx/Dynamic-Shadows-For-Windows).

## Credits

Phoenix builds on the work of these projects.

- [Dynamic Shadows](https://github.com/fairytail-s/Dynamic-Shadows) by fairytail-s provides the original terrain shadow implementation.
- [custombuffer](https://github.com/fairytail-s/custombuffer) by fairytail-s is the original Custom Buffers project.
- [HynisLoader](https://github.com/HynisDev/HynisLoader) by congcq is the basis for Phoenix’s resource pack loader.
