# What Apple allows, and how it works on each platform

## What a game can and can't do

| | |
|---|---|
| Draw its own picture on the TV, different from the phone's | **Yes.** When the player mirrors the phone, the TV is a second screen and the game opens a window on it. So does a cable (HDMI or USB-C adapter) |
| Start screen mirroring, or open its list | **No.** Only the player can: Control Center > Screen Mirroring. Tell them in the game |
| Show the list of TVs for video and music | **Yes**, Apple's own list (`airplay_button_show`, `airplay_picker_show`) |
| Read that list, or connect to a TV by itself | **No** |
| Know whether there is any TV in the network | **Yes**, yes or no (`airplay_discovery_start`) |
| Run something on the Apple TV, or exchange data with it | **No.** For that you would make a tvOS app |
| Set the TV's volume | **No.** Only the volume of the video or music |
| End mirroring | **No.** `airplay_disconnect` closes the game's window; the TV then mirrors the phone again |

Apple has no function to open the list from a button of your own. `airplay_picker_show` presses the button inside Apple's
`AVRoutePickerView`. If a later iOS changes that view it answers `NotSupported`; `airplay_button_show` shows Apple's real button and is
the safe way.

## Platforms

| | What runs | Limits |
|---|---|---|
| **iOS, iPadOS** | `UIWindow` on the second `UIScreen`, `AVRoutePickerView`, `AVRouteDetector`, `AVPlayer` | iOS 15 or newer |
| **macOS** | `NSWindow` on the second `NSScreen`, the same AVFoundation classes | the player chooses the TV as a *separate display*. A second monitor looks the same to a game, so `auto_open` is off: ask the player, then call `airplay_screen_open` |
| **HTML5** | Safari's `<video>` and its list of TVs | Safari only; media only, no second screen. |
| **Windows, Linux, Android** | only the simulated TV, in GML | `airplay_is_supported()` is false. Apple has no AirPlay sender for them |

The picture goes from the game's surface to an `IOSurface` and to an `AVSampleBufferDisplayLayer`. `airplay_screen_begin(max_height)` limits its
size: each picture is copied once through memory, so 1080 lines is a good limit on phones.

The picture has two ways to the second screen on iOS. A phone shares the picture between OpenGL and the screen; the simulator can't, so it
reads the pixels, which is slow. **Only the simulator's route has been run.** If a phone refuses the first, it takes the second by itself.

When a TV changes its mode, iOS takes the screen away and brings it back as a new one. GMAirPlay waits 0.7 seconds and moves its window there:
the game gets `ScreenConnected` again with the new size, and no `SessionEnded`.

## iOS 27 and GameMaker 2024.14

iOS 27 stops apps that were built with Xcode 27 and don't use UIKit *scenes*. GameMaker 2024.14's iOS apps don't. This is not about this
extension: in the iOS 27 simulator any such game stops at start. The autotest marks its app as built with the iOS 18 SDK to get past it. For
real phones build with an older Xcode until GameMaker changes it (not tried here). GMAirPlay has code for both worlds: it uses the
external display's scene (`windowExternalDisplayNonInteractive`) if the app has one, else `UIScreen`. Only the `UIScreen` way has been run.

## Between the GML and the native code

The public functions are in the script `GMAirPlay_Tools`: they check arguments, count answers, keep the state and contain the simulated TV.
Below them are six raw functions. `spec.gmidl` defines them and extgen writes the glue.

| Raw function | |
|---|---|
| `__airplay_get_platform()`, `__airplay_is_supported()` | |
| `__airplay_start(options_json, on_event)` | `on_event(json)` is extgen's callback, called on the game's thread |
| `__airplay_command(request, name, data_json)` | answered with the event `response` and the same number |
| `__airplay_submit(width, height, fit)` | sends the surface that is the render target now to the second screen |
| `__airplay_stop()` | |

Commands: `discovery_start`, `discovery_stop`, `picker`, `button`, `button_hide`, `screen_open`, `screen_close`, `disconnect`, `media_load`,
`media_play`, `media_pause`, `media_stop`, `media_seek`, `volume`, `mute`, and for the autotest `test_pixel`.
Events: `response`, `found`, `devices`, `screen`, `route`, `media`, `volume`.

## Working on it

1. Change `spec.gmidl`, `src/`, `GMAirPlay.js` or the scripts. Never `code_gen` or the function list in `GMAirPlay.yy`.
2. After a change of `spec.gmidl`: `bash tools/extgen_on_mac.sh`. It runs `tools/sync_yy.py`, which puts back what extgen doesn't know.
3. Run the tests: [TESTING.md](../TESTING.md).
