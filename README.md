# Display Manager

I built Display Manager because I wanted to use only my external monitor with my MacBook open. The Displays settings on my MacBook had no option to turn off just the built-in screen. This app adds that switch to the menu bar so I can keep using the MacBook keyboard and trackpad.

Display Manager runs on Apple silicon MacBooks with macOS 13 or later.

## Download and install

[Download the latest release for Apple silicon](https://github.com/qianwch/display-manager/releases/latest/download/DisplayManager-macOS-arm64.zip). Unzip the archive, move the app to your Applications folder, and open it. The app has a Chinese-language menu. Release builds use an ad hoc code signature and have not been notarized by Apple. macOS may ask you to review the app on first launch.

## Display controls

Click the two-display icon in the menu bar to see the current status. The following controls appear when a physical external display is connected.

- **External display only** turns off the built-in panel and removes it from the desktop layout after a physical external monitor is awake.
- **Restore built-in display** enables the built-in panel while the lid is open.
- **Mirror** shows the same desktop on the active physical displays. **Extend** gives each display its own desktop. If only one external monitor is active and the lid is open, choosing either mode first enables the built-in display. If two external monitors are already active, the choice applies to those monitors.
- **Main display** appears only in extended mode. Choose a screen to make it primary while keeping the relative positions of the desktops. A checkmark identifies the current primary display.

Connecting a monitor leaves the current configuration in place until you choose a mode. If Display Manager turned off the built-in panel, it tries to restore it when the last physical external display disconnects and the lid is open. Keep the app running for this recovery behavior. With a stable display configuration, the app waits for macOS notifications and performs no scheduled display checks, including in external-only mode.

While the built-in display is disabled by the app, it listens for display and lid changes. If you unplug the last monitor with the lid closed, recovery waits until you open it. When macOS temporarily lists only a placeholder desktop, the app uses the panel ID it recorded before disconnection to request reconnection. It checks that the built-in panel has rejoined the desktop. If the request fails to bring it back and only the placeholder remains, the app also asks macOS to restore its saved display configuration.

## Automatic updates

Sparkle periodically checks GitHub Releases and downloads available updates. A downloaded update normally installs when the app quits. Choose **Check for Updates** in the menu for an immediate check. The app verifies an Ed25519 signature on both the update feed and the archive before installing an update.

## Build and test

Install Xcode or the Command Line Tools on an Apple silicon Mac, then run these commands from the project root:

```sh
make          # Build and locally sign the menu bar app
make test     # Run the display controller and layout tests
make status   # Inspect the current display configuration without changing it
```

The build downloads a pinned Sparkle SDK and checks its SHA-256 digest. The app uses AppKit, Core Graphics, and private SkyLight functions to disconnect and reconnect the built-in display. Test that behavior again after major macOS upgrades.

For a hardware check, start with both screens enabled. Select external-only mode and verify that the internal panel is dark and the pointer stays on the external desktop. Restore the built-in display, switch back to external-only mode, then unplug the last monitor and confirm the internal screen lights up and shows the desktop. Repeat with the lid closed before unplugging and open it afterward.

## Publish a release

Push the release commit, then create and push an annotated version tag. The tag annotation becomes the GitHub Release notes. For example:

```sh
git tag -a v1.0.1 -m "Describe the changes in this release"
git push origin v1.0.1
```

Only a new tag matching `vMAJOR.MINOR.PATCH` triggers the release workflow. GitHub Actions takes the version from the tag, runs the tests, builds the arm64 app, and publishes the ZIP, SHA-256 checksum, and signed Sparkle feed on the matching GitHub Release. The workflow reads the project signing key from the `SPARKLE_PRIVATE_KEY` repository secret.
