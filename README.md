# Dial Timer

Yet another stupid little macOS countdown timer, because I couldn't find one that does exactly what I want.

## Build

Requires macOS 26 or later and the Xcode Command Line Tools for macOS 26 or later. From this directory run

```sh
./build.sh
```

The script builds and signs the app for the current Mac, then packages it in `build/DialTimer.dmg`. Open the DMG and drag **Dial Timer.app** onto the **Applications** shortcut to install it. To run the app directly from the build folder, use `open "build/Dial Timer.app"`.
