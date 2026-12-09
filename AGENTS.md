# CF-MenuBar (`CF-Menu`)

- **Language / Toolchain**: Swift 5.9+ (Xcode / Swift 6 toolchain) + C (`CFMenuGIFCodec`) targeting `arm64-apple-macosx14.0`.
- **Build**: `./build.sh` compiles `Sources/CFMenu`, `Sources/CFMenuFanHelper`, `Sources/CFMenuFinderExt`, `Sources/CFMenuMediaBridge`, and `Sources/CFMenuGIFCodec` into `build/stage/CF-Menu.app`.
- **Package DMG**: `./Tools/make-dmg.sh` produces `dist/CF-Menu-<version>.dmg`.
- **CI / Verification**: Run `./ci.sh` before every commit. It checks branding/URL hygiene and builds + verifies `CF-Menu.app`.
- **Network & Privacy Policy**: `CF-Menu` must never contact third-party servers. All update/price endpoints point exclusively to `github.com/ClankerFarm/CF-MenuBar`.
- **Releases**: Tags follow `vX.Y` / `vX.Y.Z`. Ask before pushing to `main`, merging, deleting, or publishing releases.

Følg ClankerFarm-standarden (skill: clankerfarm-standard).
