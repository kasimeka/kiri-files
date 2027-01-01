# kiri-files

The file manager of [kirizuku](https://github.com/kasimeka/kirizuku), as a sandboxed **Lua 5.4.9** extension. It browses, searches and manages your files, `Android/data` and `Android/obb` included, through the public [extension API](https://github.com/kasimeka/kirizuku/blob/main/docs/lua-extensions.md) and nothing else.

kirizuku 2.3.0 and newer have it built in. New versions arrive by themselves, or from **Extensions -> Manage extensions -> Check for updates**. **App icon**, in Manage extensions, shows it among your apps as **kiri Files**.

With the service started as root it also reaches other apps' data and the system. kirizuku asks for that by itself, and the extension asks once more before its first change there.

A work profile is listed beside the other storages, and copying and moving work both ways. kirizuku asks for that by itself too. It needs kirizuku 3.3.0 or newer, and the profile must not be paused. Android takes no name there that starts with a dot, so such files and folders are left out and counted as skipped.

## Structure

- `manifest.lua` — what kirizuku reads about the extension, here and in the package.
- `init.lua` — the screens; the rest of the code is in `src/`, with the texts in `src/strings/` (English and simplified Chinese).
- `test.lua` — stays out of the package.
- `scripts/build-zip.sh` — packages the extension into `dist/files.zip`.

`test.lua` runs in the real Lua VM, as part of kirizuku's own tests: put `files.useLocal=true` and `files.dir=<this folder>` in kirizuku's `local.properties`, then run `./gradlew :manager:testDebugUnitTest --tests '*AllExtensionsLuaTest*'`.

## Cutting a Release

Raise the version in `manifest.lua`, then push it as a tag: `v2.3.0` for version 2.3.0. To build the new version into kirizuku too, raise the tag in its `settings.gradle`.
