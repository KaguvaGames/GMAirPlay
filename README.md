# GMAirPlay

A TV with AirPlay as a GameMaker game's second screen. When the player mirrors an iPhone, iPad or Mac, the game draws its own picture on the TV,
different from the one on the phone. Video and music can play on the TV too, through Apple's own list. One GML API (`airplay_*`) on iOS, macOS
and Safari, and a **simulated TV** on every platform.

Its sister [GMChromecast](https://github.com/KaguvaGames/GMChromecast) has the same functions, events and values (`chromecast_*`). How to support both: [docs/BOTH.md](docs/BOTH.md).

**It has never run with a real TV.** What was checked, and what you need to check: [TESTING.md](TESTING.md).

| Platform | What runs | Built | Autotest |
|---|---|---|---|
| iOS 15+ | second screen, Apple's picker, media | app for device and simulator, unsigned | 156 passed, 0 failed in the iOS 27 simulator, with a virtual second screen |
| macOS | second screen, Apple's picker, media | dylib (arm64 + x86_64) | 149 passed, 0 failed, with the second screen in a window |
| HTML5 (Safari) | media and Apple's list; no second screen | yes | 128 passed, 0 failed in Edge, with a stand-in for Safari |
| Windows | simulated TV only | no native code | 113 passed, 0 failed |
| Android | simulated TV only | demo APK | 113 passed, 0 failed in an Android 15 emulator |
| Linux | simulated TV only | no native code | 113 passed, 0 failed |

## When to use it

**A good choice for:**

- iPhone, iPad and Mac games that draw one picture for the TV and a private one for the player.
- Second screens drawn with normal GameMaker code, with no web page to write and no developer registration.

**Better with something else:**

- Showing the same picture on the TV: the player can mirror the device without any extension.
- Android players: use GMChromecast. This one has only a pretend TV there.
- A TV that the game connects by itself: Apple doesn't allow it, so the player must start mirroring. No real TV was tested.

## What Apple allows

- **Yes:** a picture of the game's own on the TV while the phone is mirrored, and video or music on a TV the player picks.
- **No:** a game can't start or end mirroring, can't see which TVs there are, and can't run or exchange anything on the Apple TV.

So the game has to tell the player: *open the Control Center, tap Screen Mirroring, choose the TV*. The full list is in
[docs/PLATFORMS.md](docs/PLATFORMS.md), with a problem of iOS 27 that concerns every GameMaker 2024.14 game.

## Quick start

1. Put these in your game: the extensions `GMAirPlay` and `ExtensionCore`, and the scripts `GMAirPlay_API`, `GMAirPlay_Tools`,
   `ExtensionCore_api`, `ExtensionCore_exports`.
2. In a persistent object's Create:

```gml
airplay_init({ simulate: !airplay_is_supported() }, function(_e) {
    if (_e.type == AirplayEvent.ScreenConnected) show_debug_message("The TV is " + string(_e.screen.width) + " x " + string(_e.screen.height));
});
```

3. In its Post Draw event:

```gml
var _tv = airplay_screen_begin();       // undefined while there is no TV
if (_tv != undefined) {
    draw_clear(c_black);
    draw_board(_tv.width, _tv.height);  // what everybody may see
    airplay_screen_end();
}
```

4. On the phone, draw the private part; `airplay_is_connected()` says whether the board is on the TV already.

On iOS the game's picture appears on the TV as soon as the player starts mirroring. On a Mac, where a second screen may just be a monitor, call
`airplay_screen_open()` when the player agrees. To try it on a Mac without a TV: `airplay_screen_open({ windowed: true })`.

Without any Apple device, `airplay_simulation_set_connection(true)` is the player turning mirroring on, and
`airplay_simulation_get_surface()` is the TV's picture, to draw somewhere in your window.

Video or music on the TV:

```gml
airplay_media_load("https://example.com/film.mp4", { title: "The film" });
airplay_button_show(display_get_gui_width() - 80, 16, 64, 64);     // Apple's button: the player picks the TV
```

## Extension options

| | |
|---|---|
| Play on in the background | adds iOS's background mode `audio`. Off: Apple wants a reason for it in the review |

## Documentation

- [docs/GMAirPlay.md](docs/GMAirPlay.md): every function, event and value
- [docs/PLATFORMS.md](docs/PLATFORMS.md): what Apple allows, how it works, working on it
- [docs/BOTH.md](docs/BOTH.md): Chromecast and AirPlay in one game
- [TESTING.md](TESTING.md): what was checked, and the checklist with a real TV

## The demo

`source/GMAirPlay_gml`. **Party map:** two to four players pass one phone. Each sees only their own cards; the TV shows the map and the scores.
**Remote control:** a film and its volume. **Tests:** the autotest.

GMAirPlay: free to use, also in games you sell. Your game's credits must say "Uses GMAirPlay by Kaguva Games". See [LICENSE](LICENSE). Only Apple's system frameworks are used.

## Support

GMAirPlay is free, also in games that you sell (see the licence). If it helps your game, you can support Kaguva Games
on Ko-fi: https://ko-fi.com/kaguva. Tips pay for new extensions and test devices. They are never required.
