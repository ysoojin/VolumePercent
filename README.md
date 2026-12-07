# VolumePercent

Independent volume HUD tweak by ysoojin for iOS 17 and Dopamine RootHide.

## Features
- Five percentage point adjustment per hardware volume button press.
- Black percentage text centered inside the vertical volume HUD.
- Transparent label background.
- Automatic DEB publishing to GitHub Releases.

## Compatibility
Beta 15 was tested on iPhone 14 Pro Max, iOS 17.0 (21A329), Dopamine RootHide. The trace confirmed 30 nonzero volume changes of five percentage points between 50% and 100%. Other devices, OS versions, audio routes and the lower boundary have not been verified. Version 1.0.0 retains the adjustment logic and removes diagnostic logging.

## Install
Download the RootHide DEB from [Releases](https://github.com/ysoojin/VolumePercent/releases), install via Sileo or Filza, and respring. Remove conflicting volume HUD tweaks first. If problems occur, disable or uninstall this package and respring.

## Build
Use RootHide Theos on macOS with an iOS SDK:
```sh
make clean package FINALPACKAGE=1
```
Successful main-branch builds publish versioned DEBs to GitHub Releases. Beta versions are marked as prereleases.
