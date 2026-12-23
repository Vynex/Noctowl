<img src="images/icon.png" alt="Noctowl logo" width="128">

# Noctowl

[Download the latest release][download-latest]

Please note the latest release requires macOS Ventura (13.0) or higher.

## About

**Noctowl keeps your Mac awake with the lid closed.**

Close the lid and a MacBook normally goes to sleep, which stops your music, downloads and
anything else that was running. Noctowl adds one switch to the menu bar that flips that off, so
your Mac keeps going with the lid shut.

Under the hood it toggles the system's `pmset disablesleep` setting, nothing more.

## Installation

1. Download `Noctowl.dmg` from the [latest release][download-latest]
1. Open it and drag `Noctowl.app` to your `Applications` directory
1. Open Noctowl. macOS will say it can't be opened because it isn't signed with a paid Apple
   developer account. Go to **System Settings → Privacy & Security**, scroll down, and click
   **Open Anyway** next to Noctowl (you only do this once). Or run this in Terminal:
   `xattr -dr com.apple.quarantine /Applications/Noctowl.app`
1. Click the moon in the menu bar and choose **Keep My Mac Awake**
   (or Option-click the icon to switch it without opening the menu)
1. *Optional*: Choose **Keep My Mac Awake for 15 Minutes** to have it switch itself off. Change the
   length, or make Option-click start this timer, in **Settings…**. If the lid is closed when time
   runs out, your Mac goes to sleep, unless an external display is connected (you can change both
   there)
1. *Optional*: Choose **Open at Login**

The first time you use the switch, Noctowl asks for permission. See the FAQs below.

## Caveats

- Please be careful: with this on, a closed Mac keeps running. In a bag it can get hot and drain
  the battery, so switch it off when you're done. The setting survives restarts.
- A timer only runs while Noctowl does. Quitting ends it early. If Noctowl crashes, it turns the
  setting off the next time it opens, if the time has passed.

[download-latest]: ../../releases/latest

## FAQs

### What permission is Noctowl asking for?

Changing this setting needs administrator rights. To grant them, switch Noctowl on under *Login
Items → Background App Activity* when asked. You do this once, and it never asks again, even when
it opens at login. This installs a small background helper that can do exactly one thing: turn this
setting on or off.

### How can I take that permission away?

Choose **Remove Permissions** in the menu. macOS also remembers your approval, so Noctowl then
points you to *Login Items & Extensions* to switch it off.

### Noctowl keeps asking for permission even though I switched it on

This is a macOS quirk. Sometimes macOS keeps an app's background approval stuck in a "pending"
state, so Noctowl looks switched on in Login Items & Extensions while macOS still says it needs
approval. It's most common when an app has been replaced or rebuilt in place.

Try switching it off and on once more, then quit Noctowl and open it again.

## Building from source

```sh
./build.sh
open build/Noctowl.app
```

## Thanks

The icons used in this app are inspired by [Bluesnooze](https://github.com/odlp/bluesnooze).
