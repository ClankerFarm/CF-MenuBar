# ClankerBar

A macOS menu bar utility built by ClankerFarm for macOS 14+ (Apple Silicon).

## Features

- System monitor (CPU, memory, disk, network, speed test, sensors)
- Dynamic Island / notch media controls with lyrics lookup and live equalizer
- Smooth scrolling with per-app profiles and mouse/trackpad enhancements
- Window management, switcher, shelf, command bar, radial menu, and Finder helpers
- Local screenshot & screen recording capture/editor, clipboard history, snippets, keep-awake, Homebrew manager, and cleaner/uninstaller

## Building & Packaging

```bash
# Run checks and build ClankerBar.app
./ci.sh

# Package dist/ClankerBar-<version>.dmg
./Tools/make-dmg.sh
```

## License

Licensed under the [PolyForm Strict License 1.0.0](LICENSE.md). Third-party notices for vendored MIT components are preserved in `Resources/FinderNewFileTemplates/LICENSE-MenuWish.txt` and `Sources/CFMenuGIFCodec/vendor/cgif/LICENSE`.
