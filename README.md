# Window Presets

A macOS menu bar app that saves and restores window sizes and positions on one physical display. Keep a work layout for an ultrawide, another for the built-in display, or several layouts for the same monitor.

## Install

Requires macOS 13 or later and the Xcode Command Line Tools with Swift 5.9 or later.

```sh
git clone https://github.com/the-sides/macos-window-presets.git
cd macos-window-presets
./install.sh
```

The installer builds and opens `~/Applications/Window Presets.app`. From the app’s menu bar icon, choose **Enable Accessibility…** and turn on **Window Presets** in System Settings. To start using the app again after quitting or restarting, open it from your Applications folder.

If **Enable Accessibility…** is still shown after an update, remove the existing Window Presets entry with the minus button in Accessibility settings. Then use the plus button to add the current app from `~/Applications` and turn it on. The default ad-hoc signature can change with each new build. If you already have a trusted code-signing identity, set `WINDOW_PRESETS_SIGN_IDENTITY` to the same identity on each install so macOS can recognize updates.

## Save and apply a preset

Use the menu bar icon or press **Control–Option–Command–W**. The shortcut opens the menu next to the pointer on either display, including when the menu bar only appears on the primary display.

1. Arrange the windows on the monitor you want to save.
2. Choose **Save Preset…**, pick that display, then name the layout.
3. To restore it, choose **Apply Preset** and select the named layout. The app restores the windows it can without showing a popup.

Window Presets matches already-open windows by app, window identifier, and title. A single open window can also be matched by app alone when it was the app’s only window at capture. Matching windows on other displays are moved to the saved display. Unrelated and ambiguous windows are left in place. A disconnected display’s presets appear as **Unavailable**. Mirrored displays are unavailable because they share a desktop.

Only adjustable, regular windows on the current desktop are captured. Minimized, hidden, and fullscreen windows are excluded. For windows spanning more than one display, the largest overlap decides which display owns the window. If a saved rectangle no longer fits on the monitor, it is fitted within the current display bounds. Individual apps may enforce their own minimum window sizes.

Preset names, display identifiers, app identifiers, matching window titles, and window geometry are stored locally in `~/Library/Application Support/Window Presets/presets.json`.

## Verify

Run `./test.sh` for automated checks covering four-app matching, display isolation, reconnects, ambiguous matches, and preset storage.

For a manual check, arrange four different apps on one monitor and leave another window on a second monitor. Save the preset, then move and resize the four windows on the first monitor. Apply the preset and compare both monitors. Move one of the four windows to the second monitor and apply the preset again. The moved window should return to its saved position on the first monitor while the unrelated window stays in place. Disconnect the first monitor to verify the preset becomes unavailable, then reconnect it to check that it becomes available again.
