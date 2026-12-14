# Testing GMAirPlay

## Checked without a TV

Nothing was sent to a TV or speaker, and none was looked for.

| | Result |
|---|---|
| iOS 27 simulator with a virtual second screen of 1280 x 720 | 156 passed, 0 failed in the iOS 27 simulator, with a virtual second screen |
| macOS, with the second screen in a window | 149 passed, 0 failed, with the second screen in a window |
| HTML5, headless Edge, with a stand-in for Safari (`?airplay_mock=1`) | 128 passed, 0 failed in Edge, with a stand-in for Safari |
| Windows | 113 passed, 0 failed |
| Linux | 113 passed, 0 failed |
| Android 15 emulator | 113 passed, 0 failed in an Android 15 emulator |

The autotest covers: answers before `init`, the simulated TV, the second screen opening and closing, pictures on it (colours and orientation,
read back from the picture that is handed to the screen), 120 pictures in a row without a drop, media from a server on the same computer,
errors and timeouts, shutting down and starting again, the party game's rules and that no card goes to the TV.

## Not checked

- The way a real phone hands pictures to the screen: the simulator can't do it and uses a slower one (docs/PLATFORMS.md).
- Anything with a real Apple TV or AirPlay television, or a real iPhone or iPad.
- Apple's list of TVs: the button is shown in the test, nothing is chosen.
- `airplay_discovery_start` with Apple's code: it would search the real network.
- A Mac with the TV as a separate display.
- Real Safari. The web tests use the stand-in.
- An app that uses UIKit scenes.

## With a real TV

You need an iPhone or iPad and an Apple TV or AirPlay television in the same Wi-Fi. Use a build that starts on your phone: see the note on
iOS 27 in [docs/PLATFORMS.md](docs/PLATFORMS.md).

1. Start the demo > Party map, two players. Cards and map are on the phone.
2. Control Center > Screen Mirroring > your TV. The TV shows the map alone, with no black flash of the phone's picture staying on; the phone shows only the
   cards.
3. Play a few cards: the TV follows. Check that the picture is sharp, the right way up and not cut at the edges.
4. Lock the phone and unlock it; go to the home screen and back: the map is on the TV again.
5. **Leave TV**: the TV shows the phone again. End mirroring: the game goes on with the map on the phone.
6. Without mirroring: Remote control > Play a film, then tap Apple's button and choose the TV. The film moves to the TV; Pause, +30 s and Stop work.
7. The same with mirroring on: the film plays over the map and the map comes back after Stop.
8. A cable instead of AirPlay: steps 1 to 3.
9. A Mac: Control Center > Screen Mirroring > the TV, *Use As Separate Display*; in the demo **Use screen 2**.
10. Safari on an iPhone, the web build: step 6.

## Run the autotest

| | |
|---|---|
| macOS | `bash tools/mac/sync_mac.sh`, then on the Mac `bash tools/mac/run_mac.sh` |
| iOS simulator | on the Mac `bash tools/mac/ios_sim.sh` |
| iOS, build for a device | on the Mac `bash tools/mac/ios_build.sh` |
| HTML5 | `bash tools/web/run_web.sh <out folder>` |
| Windows | `bash tools/windows/all.sh <out folder>` (copies to the Windows PC, builds and runs there) |
| Android | `tools/android/build_apk.ps1 -Config Autotest`, then install the APK: the test starts by itself |

In the demo, **Tests** runs the same thing. Results are in `gmairplay_autotest_log.txt` in the save folder.
