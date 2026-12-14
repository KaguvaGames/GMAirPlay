# GMAirPlay: functions

## How calls answer

- Every function can be called on every platform. One that can't do its job returns an error code; nothing crashes.
- A function that can fail returns a `AirplayError` at once. `Ok` means accepted. `airplay_last_error()` says in words why a call was refused.
- A function with a `callback` calls it exactly once, always on a later frame, with
  `{ success, code, error, sdk_code }`. That also holds when the call was refused at once, when there is no answer
  (`Timeout` after 30 s), and when the game calls `airplay_shutdown` first (`Cancelled`).
- Everything else comes as an event to the function given to `airplay_init` or `airplay_set_listener`.
- Bind callbacks to a struct or to a persistent object: an ordinary instance may be gone when the answer comes.

### Start and stop

#### `airplay_init([options], [on_event])`

Starts GMAirPlay. Call it once, early. When the player mirrors the device to a TV, the game gets a window on it.

- **options** (Struct)
  - `auto_open`: open the second window by itself as soon as there is a second screen. Default: true on iOS, false on macOS, where a second screen may just be the player's other monitor
  - `simulate`: true: use the simulated TV instead of AirPlay (default false)
- **on_event** (Function): function(event); see AirplayEvent

#### `airplay_shutdown()`

Closes the second window, stops the media and stops. Callbacks that still wait get Cancelled.

#### `airplay_is_initialized()`

Returns Bool.

#### `airplay_is_supported()`

iOS, macOS, and Safari. Elsewhere only the simulated TV.

Returns Bool.

#### `airplay_get_features()`

Returns Real: AirplayFeature flags.

#### `airplay_has(feature)`

- **feature** (Real): AirplayFeature

Returns Bool.

#### `airplay_get_version()`

Returns String: for example "GMAirPlay 1.0.0 (iOS 27.2)".

#### `airplay_last_error()`

Returns String: why the last call that failed did.

#### `airplay_set_listener(on_event)`

- **on_event** (Function): function(event), or undefined. Events from before the first listener are kept (64) and come at once

### Finding and choosing a TV

#### `airplay_get_state()`

Returns Real: AirplayState.

#### `airplay_is_connected()`

Returns Bool.

#### `airplay_get_device()`

Returns Struct, Undefined: the TV of the session: { device_id, name, model }. Apple tells a game only the name, and not always.

#### `airplay_discovery_start()`

Finds out whether there is anything to play video on in the network: the state becomes Available. It costs battery: start it on the page with the AirPlay button and stop it after. Which TVs there are, only the player sees.

#### `airplay_discovery_stop()`

#### `airplay_devices_get()`

Returns Array<Struct>: the second screens connected to this device: { device_id, name, model }. On macOS also monitors.

#### `airplay_picker_show()`

Opens Apple's list of TVs and speakers for the game's video and music. In Safari, call it in the step of a tap or click. It can't start screen mirroring: that is in the Control Center.

#### `airplay_button_show(x, y, width, height)`

Shows Apple's own AirPlay button over the game, at a place in the GUI layer; a tap on it opens the list of airplay_picker_show. Call it again to move it.

#### `airplay_button_hide()`

#### `airplay_disconnect([stop], [callback])`

The game leaves the TV: its window on the second screen closes and its media stop. A mirrored TV then shows the same as the phone again; mirroring itself ends only in the Control Center. airplay_screen_open goes back.

- **stop** (Bool): false: the media play on

### The second screen: the TV shows a picture of its own, the phone another

#### `airplay_screen_open([options], [callback])`

Opens the game's window on the second screen. Needed only after airplay_disconnect, or with auto_open off.

- **options** (Struct)
  - `device_id`: which one of airplay_devices_get (default: the first)
  - `windowed`: true: an ordinary window on this screen, to test without a TV (macOS only)

#### `airplay_screen_close([callback])`

#### `airplay_screen_is_open()`

Returns Bool.

#### `airplay_screen_get()`

Returns Struct, Undefined: { device_id, name, width, height (pixels), scale, hz }.

#### `airplay_screen_begin([max_height])`

Starts drawing the TV's picture: until airplay_screen_end everything drawn goes to the TV, with (0, 0) at its top left. In a draw event, best Post Draw. Returns undefined while there is no second screen: then draw nothing.

- **max_height** (Real): a 4K TV needs no 4K picture: the size is halved until it fits (default 1080)

Returns Struct, Undefined: { width, height } of the picture.

#### `airplay_screen_end()`

Ends airplay_screen_begin and shows the picture on the TV.

#### `airplay_screen_draw_surface(surface, [fit])`

Shows a surface of the game on the TV. Instead of airplay_screen_begin and airplay_screen_end, when the game has the picture already. Not between surface_set_target and surface_reset_target.

- **fit** (Real): 0 (default): whole picture with black bars, 1: fills the TV and cuts the edges, 2: stretched

### Media

#### `airplay_media_load(url, [options], [callback])`

Loads a video or a song. It plays on the TV the player chose with the AirPlay button or the picker, or over the game's picture on the second screen; without a TV only its sound, on this device. The TV itself loads the address.

- **options** (Struct): title, autoplay (true), position (0, in seconds), live (false)

#### `airplay_media_play([callback])`

#### `airplay_media_pause([callback])`

#### `airplay_media_stop([callback])`

#### `airplay_media_seek(seconds, [callback])`

#### `airplay_media_get_status()`

Returns Struct: { state (AirplayMedia), position, duration (seconds; 0 = unknown or live), url, title, error }.

### Volume

#### `airplay_volume_set(volume, [callback])`

The volume of the video or music of airplay_media_load, 0 to 1. Apple lets no game change the TV's own volume.

#### `airplay_volume_get()`

Returns Real: 0 to 1.

#### `airplay_mute_set(muted, [callback])`

#### `airplay_mute_get()`

Returns Bool.

### The simulated TV: airplay_init({ simulate: true }). Works on every platform, sends nothing into the network. Its picture is

#### `airplay_simulation_is_enabled()`

Returns Bool.

#### `airplay_simulation_fail_next(code)`

The next command fails with this AirplayError.

#### `airplay_simulation_set_connection(on)`

true: the player turns on screen mirroring. false: the player turns it off, or the TV goes away.

#### `airplay_simulation_get_surface()`

The simulated TV's picture, to draw it somewhere in the game's window.

Returns Id.Surface: -1 while there is none.

## Values

Events, codes and states have the same names and numbers in GMChromecast (`Chromecast...`) and GMAirPlay (`Airplay...`).

| `AirplayEvent` | | Fields of the event | Sent by GMAirPlay |
|---|---|---|---|
| `StateChanged` | 0 | `state`, `previous` | yes |
| `DevicesChanged` | 1 | `devices` | yes |
| `SessionStarted` | 2 | `device` | yes |
| `SessionResumed` | 3 | `device` | no |
| `SessionSuspended` | 4 | `device` | no |
| `SessionEnded` | 5 | `device`, `code`, `error`, `sdk_code` | yes |
| `SessionFailed` | 6 | `device`, `code`, `error`, `sdk_code` | no |
| `MessageReceived` | 7 | `text`, `data` (the JSON as a struct or array, or undefined), `channel` | no |
| `MediaStatus` | 8 | `status` (as in `airplay_media_get_status`) | yes |
| `VolumeChanged` | 9 | `volume`, `muted` | yes |
| `ScreenConnected` | 10 | `screen` (as in `airplay_screen_get`) | yes |
| `ScreenDisconnected` | 11 | | yes |
| `SimulatedPage` | 12 | `connected` | no |

Every event also has `type`.

| `AirplayError` | | |
|---|---|---|
| `Ok` | 0 | |
| `NotInitialized` | -1 | `airplay_init` has not been called |
| `NotSupported` | -2 | not on this platform or device |
| `InvalidArgument` | -3 | |
| `AlreadyInitialized` | -4 | |
| `NotConnected` | -5 | there is no TV |
| `Busy` | -6 | another connection is being made |
| `Cancelled` | -7 | by the player, or by `airplay_shutdown` |
| `DeviceNotFound` | -8 | |
| `TooLarge` | -9 | a message over 64 KB |
| `Timeout` | -10 | no answer in 30 seconds |
| `NetworkError` | -11 | |
| `MediaError` | -12 | the address can't be played |
| `NoMedia` | -13 | nothing is loaded |
| `PlatformMissing` | -14 | this browser has no AirPlay |
| `ReceiverError` | -15 | the receiver page did not start or answer |
| `SdkError` | -100 | anything else: see `sdk_code` and `error` |

| `AirplayState` | | | `AirplayMedia` | | | `AirplayFeature` | |
|---|---|---|---|---|---|---|---|
| `NotReady` | 0 | | `None` | 0 | | `Picker` | 1 |
| `NoDevices` | 1 | | `Loading` | 1 | | `DeviceList` | 2 |
| `Available` | 2 | | `Playing` | 2 | | `Messages` | 4 |
| `Connecting` | 3 | | `Paused` | 3 | | `Screen` | 8 |
| `Connected` | 4 | | `Buffering` | 4 | | `Media` | 16 |
| `Suspended` | 5 | | `Ended` | 5 | | `Volume` | 32 |
| | | | `Failed` | 6 | | `Resume` | 64 |
