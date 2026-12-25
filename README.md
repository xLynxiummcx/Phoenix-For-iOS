# Phoenix for Minecraft Bedrock on iOS

Phoenix combines Custom Buffers 3.7 and Dynamic Shadows Preview 7 in a Metal library available as a framework or dylib. Terrain shadows work with vanilla graphics. Compatible resource packs can also sample screen color, scene depth, sky reflections and camera distances.

## Install Phoenix

Back up your worlds and extract `Phoenix-v1-iOS.zip`. Start with your own clean Minecraft 1.26.71 IPA. **Install only one format.** Do not combine Phoenix with standalone CustomBuffers or DynamicShadows libraries.

### Framework

1. Use your injector to embed the entire `Phoenix.framework` folder in the app's `Frameworks` directory.
2. Add the load command `@rpath/Phoenix.framework/Phoenix`. Keep `@executable_path/Frameworks` in the app's runpath search paths.
3. Sign the embedded libraries and the app for your device, then install the signed IPA. Use standard graphics in Minecraft.

### Dylib

You'll need a valid signing certificate and an IPA signing app such as **Feather**, **ESign**, or **KSign**. Menu names vary by app. Use `Phoenix.dylib` from the extracted ZIP. If you downloaded [Phoenix-v1.dylib](https://github.com/xLynxiummcx/Phoenix-For-iOS/releases/download/v1/Phoenix-v1.dylib) separately, rename it to `Phoenix.dylib` first.

#### Step 1. Import Minecraft

1. Open your signing app and go to **Library**.
2. Tap **+** in the upper-right corner and select **Import from Files**.
3. Select your Minecraft `.ipa` file and wait for the import to finish.

#### Step 2. Inject Phoenix.dylib

1. Under **Downloaded Apps**, tap **Minecraft** and select **Sign**.
2. Go to **Advanced → Modify → Tweaks**.
3. Tap **Import**, select `Phoenix.dylib` and tap **Open**.
4. Confirm that `Phoenix.dylib` appears under **Added Tweaks**.

#### Step 3. Configure injection

1. Tap **Injection Folder**. Use `/Frameworks/` for Phoenix's default load path. If your signing app sets the load path to `@executable_path/Phoenix.dylib`, select `/` instead.
2. Leave **Inject into Extensions** enabled and keep the remaining settings unchanged.
3. Return to the Minecraft signing screen.

#### Step 4. Sign Minecraft

1. Select your signing certificate and tap **Start Signing**.
2. Wait for signing to finish, then open **Library → Signed Apps**.

#### Step 5. Export and install

1. Press and hold **Minecraft** and select **Export**.
2. Wait for packaging to finish. Find the signed IPA in the **Archives** folder in Files.
3. Install the signed IPA using your preferred installation method.

#### Step 6. Use Phoenix

1. Launch Minecraft with standard graphics.
2. Tap the half-disc in the top-left corner to open **Dynamic Shadows**.
3. Customize your shadows and tap **Apply & Save**.
4. To use Custom Buffers, activate a compatible shader pack in **Global Resources** and restart Minecraft.

You can also [build and package both formats on Windows](BUILD.md).

## Settings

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
