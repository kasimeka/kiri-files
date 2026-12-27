# kirizuku-files

The file manager of [Kirizuku](https://github.com/kasimeka/kirizuku), as a sandboxed **Lua 5.4.9** extension. It browses, searches and manages your files, `Android/data` and `Android/obb` included, through the public [extension API](https://github.com/kasimeka/kirizuku/blob/main/docs/lua-extensions.md) and nothing else.

Kirizuku 2.3.0 and newer have it built in. New versions arrive by themselves, or from **Extensions -> Manage extensions -> Check for updates**. **Add Files to your apps** in its sidebar gives it an icon of its own, as **kiri Files**.

## Structure

- `extensions/files/` — `manifest.lua`, `init.lua`, its helpers, its texts in `strings/` (English and simplified Chinese), and `test.lua`, which stays out of the package.
- `index.v3.json` — what Kirizuku reads to offer an update.
- `scripts/build-zip.sh` — packages the extension into `dist/files.kiri`, a zip.

`test.lua` runs in the real Lua VM, as part of Kirizuku's own tests: put `files.useLocal=true` and `files.dir=<this folder>` in Kirizuku's `local.properties`, then run `./gradlew :manager:testDebugUnitTest --tests '*AllExtensionsLuaTest*'`.

## Cutting a Release

Raise the version in `manifest.lua` and `index.v3.json`, then push a `v*` tag. To build the new version into Kirizuku too, raise the tag in its `settings.gradle`.
