<div align="center">

<img src="docs/icon.png" width="112" alt="">

# Naga Mac

Set up your Razer Naga on a Mac, without Windows or Razer Synapse.

<a href="https://github.com/PouriaRouzrokh/NagaMac/releases/latest/download/Naga-Mac.dmg"><img src="docs/download.svg" width="236" alt="Download for Mac"></a>

For the Naga V3 Pro, V2 Pro, V2 HyperSpeed and Pro<br>
macOS 14 or later, Apple silicon and Intel, free

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/buttons-dark.png">
  <img src="docs/buttons.png" width="900" alt="The Buttons page, with a drawing of the mouse and what each button does">
</picture>

</div>

## Install

1. [Download Naga Mac](https://github.com/PouriaRouzrokh/NagaMac/releases/latest/download/Naga-Mac.dmg), open the file and drag the app to Applications.
2. Open Naga Mac. macOS blocks it the first time, because the app isn't registered with Apple. Click **Done**, open **System Settings**, choose **Privacy & Security**, scroll down and click **Open Anyway**.
3. Connect your mouse with its cable or its 2.4 GHz dongle. The app finds it and helps you set the first button.

You only do step 2 once.

## What it does

- **Buttons.** Give any button except left click a keyboard shortcut, a media key, a mouse click, or an action such as opening an app or typing text. The app tells you when macOS or another app already uses a shortcut.
- **Profiles for Mac and Windows.** Each profile says which computer it's for and shows that computer's key names. Your buttons are stored in the mouse, so a Windows profile works on a Windows computer with nothing installed.
- **Profiles for apps.** Choose the apps a profile is for, and the mouse changes to it while you use them.
- **Speed, wheel and lights.** Set the DPI stages, how the wheel feels, the lighting, polling rate and sleep time. You can also give the mouse its own pointer and scroll speed on your Mac.
- **Several mice.** Connect more than one and each keeps its own name, profiles and settings.

<p align="center"><img src="docs/profiles.png" width="780" alt="Making a new profile, with several mice connected"></p>

## Supported mice

| Mouse | Tested on the real mouse | Buttons and DPI | Profiles | Lighting | Hypershift, double presses, wheel feel |
|---|---|---|---|---|---|
| Naga V3 Pro | Yes | Yes | 5 | Yes | Yes |
| Naga V2 Pro | Not yet | Yes | 5 | Yes | No |
| Naga V2 HyperSpeed | Not yet | Yes | 1 | None on the mouse | No |
| Naga Pro | Not yet | Yes | 5 | Yes | No |

I only own the Naga V3 Pro. Support for the other three follows what their owners recorded and published, and has only been tested on simulated mice. The app reads every change back from the mouse and tells you if it didn't stick. If you have one of them, please [say how it works for you](https://github.com/PouriaRouzrokh/NagaMac/issues/new?template=mouse.yml).

Another Razer mouse shows up by name with a link to ask for it. Over Bluetooth your buttons keep working, but changing them needs the cable or the dongle.

## Questions

**Does the app have to stay open?** Not for ordinary buttons, DPI or lights, which live in the mouse. Keep it in the menu bar for switching profiles by app, for buttons that open apps or type text, and for the separate speeds on your Mac.

**Which permissions does it need?** None to start with. Buttons that type text need Accessibility, and so does checking the shortcuts in app menus. The app asks when you first use one of them.

**Does it send anything anywhere?** No. It has no account, no analytics and no update check. New versions appear on the [releases page](https://github.com/PouriaRouzrokh/NagaMac/releases).

**How do I remove it?** Quit it from the menu bar and drag it to the Trash. Your buttons stay in the mouse.

## For developers

<details>
<summary>Build it yourself</summary>

You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
scripts/build-app.sh --install      # build and replace /Applications/Naga Mac.app
scripts/test.sh                     # unit tests, with every model simulated
scripts/app-selftest.sh nagaV2Pro   # the app's own checks in its real window, on a simulated mouse
scripts/app-selftest.sh             # the same on the connected mouse, using a spare onboard profile
swift run nagactl selftest          # writes and reads back every setting on a spare onboard profile
swift run nagactl                   # print what the mouse holds
swift run nagactl shortcuts         # print the shortcuts found on this Mac
scripts/make-dmg.sh                 # the download for a release
```

Quit the app before the two tests that use a real mouse, and leave one onboard profile free. An app you build yourself is signed ad hoc, so macOS asks for Accessibility again after each build.

- `Sources/NagaCore` has the 90-byte USB protocol, the mouse models, typed settings with read-back checks, a simulated mouse and the shortcut scanner.
- `Sources/NagaMac` is the app.
- `Sources/nagactl` is the command line tool.

To add a mouse, describe it in `MouseModel.swift` and run the unit tests, which then cover it on a simulated mouse.

</details>

<details>
<summary>How the mice behave</summary>

- Settings go through the HID interface with a 90-byte feature report. Bluetooth uses a different protocol, which the app doesn't support.
- The Naga V2 Pro and Naga Pro act on a live copy of the profile in use, so a change to that profile is written to both. The V3 Pro acts on the stored profile.
- The Naga V2 HyperSpeed only applies a change to a side button at once when the report carries that button's own transaction number.
- On the V3 Pro the wheel changes mode physically. It takes about 0.1 s, and a change sent during the previous one is dropped. The mouse won't stay in a mode that the scroll mode button is set to skip.
- Button `80` on the V3 Pro is the AI Prompt Master button by elimination. It does nothing from the factory.
- A double press is a small macro in the mouse (class `06`, up to 100). Its number is 0x4000 plus the modifiers and key, so the same one is stored once and shared by all profiles.
- The V3 Pro's battery reading stays at 100% for about the first 20 hours after a full charge. `07 80` really returns FF, so the app has nothing to correct.
- Switching profiles twice within about 50 ms makes the V3 Pro store the wrong wheel mode, so every switch waits 0.2 s.
- DPI stages are kept slowest first, so DPI up is always faster. The app lists them fastest first.
- Mac actions are stored as unusual F13–F20 combinations that the app listens for.
- Citrix Workspace 26.09 for Mac drops ⌥ from every key press in its Unicode (Automatic) input mode. Adding ⌘ would get it through, but ⌘⌥Q and ⌘⌥H close and hide things. In Scancode mode ⌥ is left Alt and ⌘ is the Windows key. The app reads the mode from Citrix's own settings and shows the fix on the button that needs it.

</details>

## Credits

The protocol facts come from [OpenRazer](https://github.com/openrazer/openrazer) (pull request 2904 and the recordings in issue 2885), [razerqdhid](https://github.com/geezmolycos/razerqdhid), [OpenSnek](https://github.com/gh123man/OpenSnek) and [MacRazer](https://github.com/SorcRR/MacRazer), and from the owners who recorded their mice for them. No code was copied from these projects.

Naga Mac is an independent project. It isn't made or endorsed by Razer. Razer and Naga are trademarks of Razer Inc.

[MIT licence](LICENSE)
