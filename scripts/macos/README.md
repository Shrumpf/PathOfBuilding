# macOS app bundle (Apple Silicon)

`build-app.sh` assembles `Path of Building.app` and a `.dmg` from this checkout and a
[SimpleGraphic](https://github.com/PathOfBuildingCommunity/PathOfBuilding-SimpleGraphic) macOS build.
Only arm64 with macOS 12 or later is supported. There is no auto-update on macOS.

## Building

```
scripts/macos/build-app.sh <simplegraphic-install-dir> [output-dir]
```

`output-dir` defaults to `build/macos` (git-ignored). The result is
`Path of Building.app` and `PathOfBuilding-<version>-arm64.dmg`. The version comes from `manifest.xml`.

The SimpleGraphic install directory (`pob`, `*.dylib`, `*.so`) comes from either:

* building SimpleGraphic per its README ("Building on macOS"), then using
  `build/macos-arm64/install`, or
* the `SimpleGraphic-arm64-osx.tar` release asset, extracted into an empty directory.

Requires the Xcode command line tools (`codesign`, `sips`, `iconutil`, `hdiutil`, `plutil`), `rsync` and `git` (the checkout must be a git repository).

## Bundle layout

```
Path of Building.app/Contents/
  Info.plist
  MacOS/
    pob                         bundle executable (SimpleGraphic launcher)
    libSimpleGraphic.dylib, libluajit-5.1.*.dylib, libEGL/libGLESv2 (ANGLE, incl. symlinks)
    lcurl.so lua-utf8.so lzip.so socket.so
    SimpleGraphic -> ../Resources/SimpleGraphic
  Resources/
    AppIcon.icns
    LICENSE.md
    SimpleGraphic/Fonts/        from runtime/SimpleGraphic/Fonts
    runtime/lua/                pure-Lua libraries (xml, dkjson, ...)
    src/                        PoB script directory (Launch.lua, Modules, Data, TreeData, ...)
      manifest.xml              copy with branch="master" platform="macos" added
      changelog.txt help.txt    from the repository root
      installed.cfg             empty
```

Why things are where they are:

* The launcher looks for the script at `<exeDir>/../Resources/src/Launch.lua`, so `src/` goes in
  `Resources/src`.
* The launcher sets `LUA_CPATH=<exeDir>/?.so`, so the Lua C modules sit next to `pob`. The dylibs use
  `@loader_path`/`@executable_path` rpaths and sit next to it as well.
* The launcher adds `<scriptDir>/../runtime/lua` to `LUA_PATH`, hence `Resources/runtime/lua`.
* SimpleGraphic's base path is the executable's directory and it loads fonts from
  `<basePath>/SimpleGraphic/Fonts`. The files live in `Resources`; `MacOS/SimpleGraphic` is a relative
  symlink so that no data files sit in `Contents/MacOS` (which `codesign` and notarization dislike).
  (Real files in `MacOS` also pass ad-hoc signing, but the symlink keeps the layout valid for
  Developer ID signing and notarization later.)
* SimpleGraphic changes into the script directory while running Lua, and PoB reads `manifest.xml`,
  `changelog.txt`, `help.txt` and `installed.cfg` from there when not in dev mode.
* `installed.cfg` makes PoB use `GetUserPath()` instead of the script directory, so builds and settings
  are not written into the bundle. `branch`/`platform` on `<Version>` in the bundled `manifest.xml` keep
  dev mode off. The repository's own `manifest.xml` is not changed. Because updates are unsupported on
  macOS, PoB does not rewrite `manifest.xml` and keeps the uncompressed Timeless Jewel cache under
  `~/Library/Application Support/Path of Building/Data/TimelessJewelData/` instead of the bundle.
* Only git-tracked files of `src/`, `runtime/lua` and `runtime/SimpleGraphic/Fonts` are bundled, so a
  development checkout's `Settings.xml`, `Builds/`, `*.bin` caches and logs never end up in the app.
  `src/Export` (data export tooling) is left out as well.

The bundle is ad-hoc signed inside-out (libraries first, then the app, without `--deep`) and verified with
`codesign --verify --deep --strict`.

## Installing and Gatekeeper

Open the `.dmg` and drag the app to `/Applications`. The build is not signed with a Developer ID or
notarized, so on first launch macOS blocks it. On macOS 15 and later, right-click > Open no longer
bypasses Gatekeeper. Open the app once, then go to System Settings > Privacy & Security and click
"Open Anyway". Alternatively, remove the quarantine attribute:

```
xattr -dr com.apple.quarantine "/Applications/Path of Building.app"
```

## User data

* Builds, `Settings.xml`: `~/Library/Application Support/Path of Building/`
* SimpleGraphic configuration (`SimpleGraphic.cfg`, `imgui.ini`): `~/Library/Application Support/SimpleGraphic/`

`AppIcon.png` is the 256x256 image from the icon resources of `runtime/Path{space}of{space}Building.exe`.
