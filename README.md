# kiri-files

The file manager of [Kirizuku](https://github.com/kasimeka/kirizuku), as a sandboxed **Lua 5.4.9** extension. It browses, searches and manages your files, `Android/data` and `Android/obb` included, through the public [extension API](https://github.com/kasimeka/kirizuku/blob/main/docs/lua-extensions.md) and nothing else.

Kirizuku 2.3.0 and newer have it built in. New versions arrive by themselves, or from **Extensions -> Manage extensions -> Check for updates**. **App icon**, in Manage extensions, shows it among your apps as **kiri Files**.

## Structure

- `manifest.lua` — what Kirizuku reads about the extension, here and in the package.
- `init.lua` — the screens; the rest of the code is in `src/`, with the texts in `src/strings/` (English and simplified Chinese).
- `test.lua` — stays out of the package.
- `scripts/build-zip.sh` — packages the extension into `dist/files.kiri`, a zip.

`test.lua` runs in the real Lua VM, as part of Kirizuku's own tests: put `files.useLocal=true` and `files.dir=<this folder>` in Kirizuku's `local.properties`, then run `./gradlew :manager:testDebugUnitTest --tests '*AllExtensionsLuaTest*'`.

## Cutting a Release

Raise the version in `manifest.lua`, then push it as a tag: `v2.3.0` for version 2.3.0. To build the new version into Kirizuku too, raise the tag in its `settings.gradle`.
