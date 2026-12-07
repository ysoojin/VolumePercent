# VolumePercent

Independent experimental volume HUD percentage tweak by ysoojin.
Target: iPhone 14 Pro Max, iOS 17.0, Dopamine RootHide.
No original VolumePercent source is included.

## Build
Use RootHide Theos on macOS with an iOS SDK:
```sh
make clean package FINALPACKAGE=1
```
GitHub Actions produces a DEB artifact when the build succeeds. Starting with beta7, successful main-branch builds publish the package to [GitHub Releases](https://github.com/ysoojin/VolumePercent/releases). Beta releases are marked as prereleases.

## Testing
This is an unverified beta. Remove other volume HUD tweaks first. Install only on a testable jailbreak, respring, and test hardware volume buttons at 0/50/100%, rotation, and HUD dismissal. If the HUD fails or SpringBoard enters safe mode, disable or uninstall this package and respring. The first version uses AVAudioSession outputVolume as a fallback and may not reflect ringer volume. Settings UI is not included yet.
