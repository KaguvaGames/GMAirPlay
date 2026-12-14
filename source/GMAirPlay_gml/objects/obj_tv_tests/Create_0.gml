/// Autotest. Everywhere: the answers without a TV, then everything against the simulated TV. On a Mac: Apple's code with the
/// second screen in an ordinary window, and media from a small server on this computer (tools/mac/media_server.pl). On iOS:
/// the same, with the second screen that is there, if any (the simulator can have one: tools/mac/ios_sim.sh). In a browser with ?airplay_mock=1: the code for Safari against a stand-in.
/// Nothing here looks for TVs in the network (airplay_discovery_start is only used with the simulated TV and the mock), and
/// a Mac's real second screen is left alone.
/// Results: the screen, the debug output ("GMAirPlay: ...") and gmairplay_autotest_log.txt in the save folder.
#macro TV_LOG_FILE "gmairplay_autotest_log.txt"

passed = 0; failed = 0; skipped = 0;
lines = [];
done = false;
step_index = 0;
step_start = current_time;
step_frames = 0;
fresh = true;                   // first call of a step
started_at = current_time;
if (file_exists(TV_LOG_FILE)) file_delete(TV_LOG_FILE);
obj_tv_app.stop();
obj_tv_app.try_until = 0;

web = os_browser != browser_not_a_browser;
mac = !web && os_type == os_macosx;
ios = !web && os_type == os_ios;
apple = ios ? "iOS" : "Mac";
second = false;                 // Apple's code has a second screen to draw on
mock = false;
media_url = "";
test_surface = -1;
held = -1;

log = function(_s)
{
    show_debug_message("GMAirPlay: " + _s);
    array_push(lines, _s);
    var _f = file_text_open_append(TV_LOG_FILE);
    if (_f >= 0) { file_text_write_string(_f, _s); file_text_writeln(_f); file_text_close(_f); }
};
check = function(_ok, _what)
{
    if (_ok) passed++; else failed++;
    log((_ok ? "PASS " : "FAIL ") + _what);
    return _ok;
};
skip = function(_what) { skipped++; log("SKIP " + _what); };
equal = function(_got, _want, _what) { return check(_got == _want, _what + (_got == _want ? "" : " (got " + string(_got) + ", want " + string(_want) + ")")); };
near = function(_got, _want, _tol, _what) { return check(abs(_got - _want) <= _tol, _what + (abs(_got - _want) <= _tol ? "" : " (got " + string(_got) + ", want " + string(_want) + ")")); };
/// Seconds in this step; on a computer too slow for 60 frames a second, time runs with the frames
waited = function() { return min((current_time - step_start) / 1000, step_frames / 60); };
real_time = function() { return (current_time - step_start) / 1000; };

events = [];
listen = function(_e) { if (instance_exists(obj_tv_tests)) array_push(obj_tv_tests.events, _e); };
find_event = function(_type)
{
    for (var _i = 0; _i < array_length(events); _i++) if (events[_i].type == _type) return events[_i];
    return undefined;
};
count_events = function(_type)
{
    var _n = 0;
    for (var _i = 0; _i < array_length(events); _i++) if (events[_i].type == _type) _n++;
    return _n;
};
/// The types of the events so far, in order: "0 2 10"
order = function()
{
    var _s = "";
    for (var _i = 0; _i < array_length(events); _i++) _s += (_i > 0 ? " " : "") + string(events[_i].type);
    return _s;
};
answers = [];                   // { name, r } in the order they came
answer = function(_name) { return method({ name: _name }, function(_r) { if (instance_exists(obj_tv_tests)) array_push(obj_tv_tests.answers, { name: name, r: _r }); }); };
answered = function(_name)
{
    for (var _i = 0; _i < array_length(answers); _i++) if (answers[_i].name == _name) return answers[_i].r;
    return undefined;
};
/// Every name got exactly one answer with this code
answers_are = function(_names, _code, _what)
{
    for (var _i = 0; _i < array_length(_names); _i++)
    {
        var _n = 0, _r = undefined;
        for (var _k = 0; _k < array_length(answers); _k++) if (answers[_k].name == _names[_i]) { _n++; _r = answers[_k].r; }
        check(_n == 1 && _r.code == _code && _r.success == (_code == AirplayError.Ok) && (_r.error == "") == (_code == AirplayError.Ok),
            _what + ": " + _names[_i] + " answers once with " + string(_code) + (_n == 1 ? "" : " (" + string(_n) + " answers)") + (_n == 1 && _r.code != _code ? " (got " + string(_r) + ")" : ""));
    }
};
clear = function() { events = []; answers = []; };
/// Four colours, so that a picture that is turned, mirrored or has swapped colours shows
paint = function(_w, _h)
{
    draw_clear(c_white);
    draw_rectangle_colour(0, 0, _w / 2 - 1, _h / 2 - 1, c_red, c_red, c_red, c_red, false);
    draw_rectangle_colour(_w / 2, 0, _w - 1, _h / 2 - 1, c_lime, c_lime, c_lime, c_lime, false);
    draw_rectangle_colour(0, _h / 2, _w / 2 - 1, _h - 1, c_blue, c_blue, c_blue, c_blue, false);
};
/// The colour of a pixel of the last picture that went to the second screen, 0xRRGGBB
pixel = function(_x, _y) { return __airplay_command(0, "test_pixel", json_stringify({ x: _x, y: _y })); };
painted = function(_w, _h, _what)
{
    equal(pixel(8, 8), $FF0000, _what + ": red at the top left");
    equal(pixel(_w - 8, 8), $00FF00, _what + ": green at the top right");
    equal(pixel(8, _h - 8), $0000FF, _what + ": blue at the bottom left");
    equal(pixel(_w - 8, _h - 8), $FFFFFF, _what + ": white at the bottom right");
};

steps = [];
step = function(_f) { array_push(steps, method(id, _f)); };

// ---------------------------------------------------------------------------------------------------- without a TV
step(function()
{
    if (fresh)
    {
        log("GMAirPlay " + GMAIRPLAY_VERSION + ", " + airplay_get_version() + ", os " + string(os_type) + ", browser " + string(os_browser));
        equal(airplay_is_initialized(), false, "before init: not initialized");
        equal(airplay_get_state(), AirplayState.NotReady, "before init: state NotReady");
        equal(airplay_picker_show(), AirplayError.NotInitialized, "before init: picker");
        equal(airplay_button_show(0, 0, 10, 10), AirplayError.NotInitialized, "before init: button");
        equal(airplay_discovery_start(), AirplayError.NotInitialized, "before init: discovery");
        equal(array_length(airplay_devices_get()), 0, "before init: no devices");
        equal(airplay_get_device(), undefined, "before init: no device");
        equal(airplay_screen_get(), undefined, "before init: no screen");
        equal(airplay_screen_begin(), undefined, "before init: nothing to draw on");
        equal(airplay_screen_end(), AirplayError.InvalidArgument, "before init: screen_end");
        equal(airplay_media_get_status().state, AirplayMedia.None, "before init: no media");
        equal(airplay_simulation_get_surface(), -1, "before init: no simulated picture");
        airplay_shutdown();
        check(true, "before init: shutdown does nothing");
        equal(airplay_disconnect(true, answer("disconnect")), AirplayError.NotInitialized, "before init: disconnect");
        equal(airplay_screen_open({}, answer("open")), AirplayError.NotInitialized, "before init: screen_open");
        equal(airplay_screen_close(answer("close")), AirplayError.NotInitialized, "before init: screen_close");
        equal(airplay_media_load("https://example.com/a.mp4", {}, answer("load")), AirplayError.NotInitialized, "before init: media_load");
        airplay_media_play(answer("play")); airplay_media_pause(answer("pause")); airplay_media_stop(answer("stop"));
        airplay_media_seek(1, answer("seek")); airplay_volume_set(1, answer("volume")); airplay_mute_set(true, answer("mute"));
        equal(array_length(answers), 0, "callbacks never come inside the call");
        check(airplay_last_error() != "", "last_error says why");
    }
    if (waited() < 0.5) return false;
    answers_are(["disconnect", "open", "close", "load", "play", "pause", "stop", "seek", "volume", "mute"], AirplayError.NotInitialized, "before init");
    return true;
});
step(function()
{
    if (!web && !mac && !ios)
    {
        equal(airplay_is_supported(), false, "no AirPlay on this platform");
        equal(airplay_get_features(), 0, "no features without the simulated TV");
        equal(airplay_init(), AirplayError.NotSupported, "init answers NotSupported");
        check(string_pos("simulate", airplay_last_error()) > 0, "and says what to do instead");
        equal(airplay_is_initialized(), false, "and leaves nothing running");
    }
    clear();
    equal(airplay_init({ simulate: true }, listen), AirplayError.Ok, "init with the simulated TV");
    equal(airplay_init({ simulate: true }), AirplayError.AlreadyInitialized, "a second init");
    equal(airplay_simulation_is_enabled(), true, "the simulated TV is on");
    check(string_pos("simulated", airplay_get_version()) > 0, "version: " + airplay_get_version());
    check(airplay_has(AirplayFeature.Picker) && airplay_has(AirplayFeature.DeviceList) && airplay_has(AirplayFeature.Screen)
        && airplay_has(AirplayFeature.Media) && airplay_has(AirplayFeature.Volume), "the simulated TV can do everything AirPlay can");
    check(!airplay_has(AirplayFeature.Messages) && !airplay_has(AirplayFeature.Resume), "but there are no messages, and no session to come back to");
    equal(airplay_get_state(), AirplayState.NoDevices, "no TV yet");
    equal(order(), "0", "one StateChanged");
    equal(airplay_disconnect(), AirplayError.NotConnected, "disconnect without a TV");
    equal(airplay_screen_close(), AirplayError.NotConnected, "screen_close without a screen");
    equal(airplay_screen_draw_surface(application_surface), AirplayError.NotConnected, "draw_surface without a screen");
    equal(airplay_button_show(0, 0, 0, 10), AirplayError.InvalidArgument, "button without a size");
    equal(airplay_button_show(10, 10, 64, 64), AirplayError.Ok, "button_show");
    equal(airplay_button_hide(), AirplayError.Ok, "button_hide");
    return true;
});
step(function()
{
    if (fresh) { clear(); airplay_discovery_start(); airplay_screen_open({}, answer("open")); }
    if (waited() < 0.5) return false;
    equal(airplay_get_state(), AirplayState.Available, "discovery: a TV is in the network");
    answers_are(["open"], AirplayError.DeviceNotFound, "no mirroring, no second screen");
    airplay_discovery_stop();
    return true;
});

// ---------------------------------------------------------------------------------------------------- the second screen
step(function()
{
    if (fresh) { if (waited() > 0) return false; clear(); }
    if (airplay_get_state() != AirplayState.NoDevices && waited() < 2) return false;
    equal(airplay_get_state(), AirplayState.NoDevices, "discovery_stop: nobody looks any more");
    clear();
    airplay_simulation_set_connection(true);
    return true;
});
step(function()
{
    if (!airplay_screen_is_open() && waited() < 2) return false;
    equal(order(), "0 1 0 2 10", "mirroring on: StateChanged, DevicesChanged, StateChanged, SessionStarted, ScreenConnected");
    equal(airplay_get_state(), AirplayState.Connected, "state Connected");
    equal(airplay_get_device().name, "Living room (simulated)", "get_device");
    var _s = airplay_screen_get();
    check(_s.width == 1280 && _s.height == 720 && _s.hz == 60 && _s.device_id != "", "screen_get: " + string(_s));
    equal(airplay_devices_get()[0].device_id, _s.device_id, "devices_get has it");
    return true;
});
step(function()
{
    var _p = airplay_screen_begin();
    if (!check(_p != undefined && _p.width == 1280 && _p.height == 720, "screen_begin")) return true;
    equal(airplay_screen_begin(), undefined, "not twice");
    paint(_p.width, _p.height);
    equal(airplay_screen_end(), AirplayError.Ok, "screen_end");
    equal(airplay_screen_end(), AirplayError.InvalidArgument, "screen_end once only");
    var _s = airplay_simulation_get_surface();
    if (check(surface_exists(_s), "simulation_get_surface"))
    {
        check(surface_getpixel(_s, 8, 8) == c_red && surface_getpixel(_s, 1272, 8) == c_lime && surface_getpixel(_s, 8, 712) == c_blue, "it has the picture");
    }
    _p = airplay_screen_begin(400);
    check(_p != undefined && _p.width == 640 && _p.height == 360, "max_height halves the picture: " + string(_p));
    paint(_p.width, _p.height);
    airplay_screen_end();
    var _own = surface_create(320, 200);
    equal(airplay_screen_draw_surface(_own), AirplayError.Ok, "screen_draw_surface");
    surface_free(_own);
    equal(airplay_screen_draw_surface(_own), AirplayError.InvalidArgument, "a surface that does not exist");
    equal(surface_get_width(airplay_simulation_get_surface()), 320, "the simulated TV shows it");
    return true;
});
step(function()
{
    if (fresh) { clear(); airplay_screen_close(answer("close")); }
    if (answered("close") == undefined && waited() < 2) return false;
    answers_are(["close"], AirplayError.Ok, "screen");
    equal(order(), "0 11 5", "events: StateChanged, ScreenDisconnected, SessionEnded");
    equal(airplay_get_state(), AirplayState.Available, "the TV is still there: Available");
    equal(airplay_simulation_get_surface(), -1, "the surface is gone");
    equal(airplay_screen_begin(), undefined, "and nothing to draw on");
    clear();
    airplay_screen_open({}, answer("open"));
    return true;
});
step(function()
{
    if (answered("open") == undefined && waited() < 2) return false;
    answers_are(["open"], AirplayError.Ok, "screen");
    equal(order(), "0 2 10", "back on the screen");
    // the film goes to the TV too, then the screen goes away: the session stays until both are gone
    clear();
    airplay_picker_show();
    return true;
});
step(function()
{
    if (fresh) { if (waited() > 0) return false; }
    if (waited() < 0.4) return false;
    equal(order(), "", "the film on the same TV is no new session");
    airplay_simulation_set_connection(false);
    return true;
});
step(function()
{
    if (waited() < 0.4) return false;
    equal(order(), "1 11", "mirroring off: DevicesChanged, ScreenDisconnected, but the film plays on");
    equal(airplay_is_connected(), true, "still connected");
    clear();
    airplay_disconnect(true, answer("leave"));
    return true;
});
step(function()
{
    if (waited() < 0.4) return false;
    answers_are(["leave"], AirplayError.Ok, "disconnect");
    equal(count_events(AirplayEvent.SessionEnded), 1, "SessionEnded");
    equal(airplay_get_device(), undefined, "no device");
    return true;
});

// ---------------------------------------------------------------------------------------------------------------- media
step(function()
{
    if (fresh)
    {
        clear();
        airplay_media_play(answer("early"));
        equal(airplay_media_load("video.mp4", {}, answer("local")), AirplayError.InvalidArgument, "a file name is no address");
        equal(airplay_media_load("https://example.com/a.mp3?x=1", { title: "Song", position: 10 }, answer("load")), AirplayError.Ok, "media_load, with no TV yet");
    }
    if (waited() < 1) return false;
    answers_are(["early"], AirplayError.NoMedia, "play without media");
    answers_are(["local"], AirplayError.InvalidArgument, "media_load");
    answers_are(["load"], AirplayError.Ok, "media_load");
    var _m = airplay_media_get_status();
    check(_m.state == AirplayMedia.Playing && _m.title == "Song" && _m.duration == 60 && _m.url == "https://example.com/a.mp3?x=1", "playing: " + string(_m));
    check(_m.position > 10.5 && _m.position <= 10.1 + real_time(), "the position runs on by itself (" + string(_m.position) + " after " + string(real_time()) + " s)");
    return true;
});
step(function()
{
    if (fresh) { clear(); held = -1; airplay_media_pause(answer("pause")); }
    if (held < 0 && waited() > 0.3) held = airplay_media_get_status().position;
    if (waited() < 0.5) return false;
    answers_are(["pause"], AirplayError.Ok, "media");
    equal(airplay_media_get_status().state, AirplayMedia.Paused, "paused");
    near(airplay_media_get_status().position, held, 0.001, "and the position stands still");
    return true;
});
step(function()
{
    if (fresh) { clear(); airplay_media_seek(59.5, answer("seek")); airplay_media_play(answer("play")); }
    if (waited() < 1) return false;
    answers_are(["seek", "play"], AirplayError.Ok, "media");
    var _e = events[array_length(events) - 1];
    check(_e.type == AirplayEvent.MediaStatus && _e.status.state == AirplayMedia.Ended && _e.status.position == 60, "the end comes as an event: " + string(_e));
    return true;
});
step(function()
{
    if (fresh)
    {
        clear();
        airplay_media_stop(answer("stop"));
        equal(airplay_volume_set(0.5, answer("volume")), AirplayError.Ok, "the volume can be set at any time");
        airplay_picker_show();
    }
    if (!airplay_is_connected() && waited() < 2) return false;
    answers_are(["volume"], AirplayError.Ok, "volume");
    equal(airplay_volume_get(), 0.5, "volume 0.5");
    equal(airplay_media_get_status().state, AirplayMedia.None, "nothing loaded any more");
    clear();
    airplay_volume_set(1.7, answer("loud"));
    airplay_mute_set(true, answer("mute"));
    return true;
});
step(function()
{
    if (waited() < 0.4) return false;
    answers_are(["loud", "mute"], AirplayError.Ok, "volume");
    check(count_events(AirplayEvent.VolumeChanged) == 2 && airplay_volume_get() == 1, "volume 1.7 is 1; two VolumeChanged");
    equal(airplay_mute_get(), true, "muted");
    return true;
});

// ------------------------------------------------------------------------------------------------------ when things go wrong
step(function()
{
    if (fresh)
    {
        clear();
        airplay_simulation_fail_next(AirplayError.NetworkError);
        airplay_mute_set(false, answer("failing"));
        airplay_mute_set(false, answer("next"));
        __airplay_request("slow", answer("slow"), 0.2);
    }
    if (waited() < 0.6) return false;
    answers_are(["failing"], AirplayError.NetworkError, "fail_next");
    answers_are(["next"], AirplayError.Ok, "only the next one");
    answers_are(["slow"], AirplayError.Timeout, "a request without an answer");
    clear();
    airplay_mute_set(false, answer("on its way"));
    airplay_shutdown();
    answers_are(["on its way"], AirplayError.Cancelled, "shutdown");
    equal(airplay_get_state(), AirplayState.NotReady, "state NotReady");
    clear();
    equal(airplay_init({ simulate: true }), AirplayError.Ok, "init again at once");
    return true;
});
step(function()
{
    if (waited() < 0.6) return false;
    equal(array_length(answers), 0, "no second answers after shutdown");
    equal(airplay_get_state(), AirplayState.NoDevices, "nothing left over from the session before");
    airplay_set_listener(undefined);
    clear();
    airplay_simulation_set_connection(true);
    return true;
});
step(function()
{
    if (waited() < 0.5) return false;
    equal(array_length(events), 0, "no events without a listener");
    airplay_set_listener(listen);
    check(find_event(AirplayEvent.ScreenConnected) != undefined, "they come with the new one");
    airplay_shutdown();
    clear();
    return true;
});

// ---------------------------------------------------------------------------------------------------------- the party game
step(function()
{
    var _g = party_new(3);
    for (var _i = 0; _i < 500 && !_g.over; _i++) party_play(_g, 0);
    equal(_i, 3 * PARTY_ROUNDS, "party game: ends after " + string(PARTY_ROUNDS) + " rounds");
    var _text = json_stringify(party_public(_g));
    check(string_pos("hand", _text) == 0 && string_pos("points", _text) == 0, "what goes to the TV has no cards in it");
    return true;
});

// --------------------------------------------------------------------------------- Apple's code: Mac (a window) and iOS
step(function()
{
    if (!mac && !ios) return true;
    equal(airplay_is_supported(), true, "Apple: supported");
    equal(airplay_init({ auto_open: false }, listen), AirplayError.Ok, "Apple: init");
    log("version: " + airplay_get_version());
    airplay_screen_open({ device_id: "screen:nobody" }, answer("wrong"));
    airplay_screen_open({ windowed: true }, answer("open"));
    return true;
});
step(function()
{
    if (!mac && !ios) return true;
    if (answered("open") == undefined && waited() < 5) return false;
    answers_are(["wrong"], AirplayError.DeviceNotFound, "Apple: screen_open with a wrong ID");
    check(count_events(AirplayEvent.DevicesChanged) >= 1, "Apple: " + string(array_length(airplay_devices_get())) + " second screen(s)" + (mac ? ", not used here" : ""));
    second = mac || array_length(airplay_devices_get()) > 0;
    if (ios)
    {
        answers_are(["open"], AirplayError.NotSupported, "iOS: no window");
        clear();
        airplay_screen_open({}, answer("open"));
    }
    return true;
});
step(function()
{
    if (!mac && !ios) return true;
    if (answered("open") == undefined && waited() < 5) return false;
    if (!second)
    {
        answers_are(["open"], AirplayError.DeviceNotFound, "iOS: no second screen");
        skip("iOS: drawing on a second screen (there is none)");
        return true;
    }
    answers_are(["open"], AirplayError.Ok, apple + (mac ? ": the second screen in a window" : ": the second screen"));
    var _s = airplay_screen_get();
    if (!check(_s != undefined && _s.width >= 640 && _s.height >= 480 && (ios || _s.device_id == "window"), apple + ": screen " + string(_s))) return true;
    equal(airplay_is_connected(), true, apple + ": Connected");
    equal(pixel(0, 0), -1, apple + ": no picture yet");
    var _p = airplay_screen_begin();
    paint(_p.width, _p.height);
    equal(airplay_screen_end(), AirplayError.Ok, apple + ": screen_end");
    painted(_p.width, _p.height, apple);
    test_surface = surface_create(321, 203);
    surface_set_target(test_surface);
    paint(322, 204);
    surface_reset_target();
    equal(airplay_screen_draw_surface(test_surface, 2), AirplayError.Ok, apple + ": screen_draw_surface");
    painted(321, 203, apple + ": an odd size");
    // GameMaker's own drawing must not notice: draw on a surface right after
    var _t = surface_create(64, 64);
    surface_set_target(_t);
    draw_clear(c_black);
    draw_set_colour(c_yellow);
    draw_rectangle(0, 0, 64, 64, false);
    draw_set_colour(c_white);
    surface_reset_target();
    equal(surface_getpixel(_t, 32, 32), c_yellow, apple + ": GameMaker draws as before");
    surface_free(_t);
    return true;
});
step(function()
{
    if (!second) return true;
    // a second of pictures, for the window and for leaks of pictures
    var _p = airplay_screen_begin(), _code = -1;
    if (_p != undefined)
    {
        paint(_p.width, _p.height);
        _code = airplay_screen_end();
    }
    if (_code != AirplayError.Ok) { if (fresh) held = 0; held++; }
    else if (fresh) held = 0;
    if (waited() < 2) return false;
    check(held < step_frames * 0.1, apple + ": " + string(step_frames) + " pictures in " + string(real_time()) + " s, " + string(held) + " dropped" + (airplay_screen_is_open() ? "" : "; the screen went away") + "; events " + order());
    surface_free(test_surface);
    clear();
    airplay_screen_close(answer("close"));
    return true;
});
step(function()
{
    if (!mac && !ios) return true;
    if (waited() < 1) return false;
    if (second) answers_are(["close"], AirplayError.Ok, apple + ": screen_close");
    equal(airplay_screen_is_open(), false, apple + ": closed");
    equal(airplay_button_show(20, 20, 64, 64), AirplayError.Ok, apple + ": Apple's button");
    equal(airplay_button_hide(), AirplayError.Ok, apple + ": and away");
    // a server on this computer (tools/mac/media_server.pl) with 30 seconds of silence
    if (file_exists("gmairplay_autotest_media.txt"))
    {
        var _f = file_text_open_read("gmairplay_autotest_media.txt");
        media_url = file_text_read_string(_f);
        file_text_close(_f);
    }
    if (string_pos("http://127.0.0.1:", media_url) != 1) { media_url = ""; skip(apple + ": media (no tools/mac/media_server.pl)"); return true; }
    clear();
    airplay_media_load(media_url + "missing.wav", {}, answer("missing"));
    return true;
});
step(function()
{
    if (media_url == "") return true;
    if (answered("missing") == undefined && waited() < 15) return false;
    answers_are(["missing"], AirplayError.MediaError, apple + ": media");
    equal(airplay_media_get_status().state, AirplayMedia.Failed, apple + ": Failed, " + airplay_media_get_status().error);
    clear();
    airplay_media_load(media_url + "silence.wav", { title: "Silence", position: 1, autoplay: false }, answer("load"));
    return true;
});
step(function()
{
    if (media_url == "") return true;
    if (answered("load") == undefined && waited() < 15) return false;
    answers_are(["load"], AirplayError.Ok, apple + ": media");
    var _m = airplay_media_get_status();
    check(_m.state == AirplayMedia.Paused && abs(_m.duration - 30) < 0.1 && abs(_m.position - 1) < 0.1 && _m.title == "Silence", apple + ": loaded " + string(_m));
    airplay_media_play(answer("play"));
    airplay_volume_set(0.25, answer("volume"));
    return true;
});
step(function()
{
    if (media_url == "") return true;
    if ((airplay_media_get_status().state != AirplayMedia.Playing || waited() < 1) && waited() < 8) return false;
    answers_are(["play", "volume"], AirplayError.Ok, apple + ": media");
    equal(airplay_media_get_status().state, AirplayMedia.Playing, apple + ": playing");
    equal(airplay_volume_get(), 0.25, apple + ": volume");
    clear();
    airplay_media_pause(answer("pause"));
    airplay_media_seek(28, answer("seek"));
    return true;
});
step(function()
{
    if (media_url == "") return true;
    if (answered("seek") == undefined && waited() < 8) return false;
    if (waited() < 0.5) return false;
    answers_are(["pause", "seek"], AirplayError.Ok, apple + ": media");
    near(airplay_media_get_status().position, 28, 0.05, apple + ": position after seek");
    equal(airplay_media_get_status().state, AirplayMedia.Paused, apple + ": paused");
    airplay_media_play();
    return true;
});
step(function()
{
    if (media_url == "") return true;
    if (airplay_media_get_status().state != AirplayMedia.Ended && waited() < 8) return false;
    equal(airplay_media_get_status().state, AirplayMedia.Ended, apple + ": ended");
    equal(airplay_is_connected(), false, apple + ": no TV was involved");
    clear();
    airplay_media_stop(answer("stop"));
    return true;
});
step(function()
{
    if (!mac && !ios) return true;
    if (waited() < 0.5) return false;
    if (media_url != "")
    {
        answers_are(["stop"], AirplayError.Ok, apple + ": media");
        equal(airplay_media_get_status().state, AirplayMedia.None, apple + ": nothing loaded");
    }
    airplay_shutdown();
    equal(airplay_get_state(), AirplayState.NotReady, "Apple: shutdown");
    clear();
    return true;
});

// iOS: the game goes on the second screen by itself, and leaves it when told to
step(function()
{
    if (!ios || !second) return true;
    if (fresh) equal(airplay_init({}, listen), AirplayError.Ok, "iOS: init with auto_open");
    if (!airplay_screen_is_open() && waited() < 5) return false;
    equal(airplay_screen_is_open(), true, "iOS: the second screen opens by itself");
    equal(count_events(AirplayEvent.SessionStarted), 1, "iOS: SessionStarted");
    airplay_disconnect(true, answer("leave"));
    return true;
});
step(function()
{
    if (!ios || !second) return true;
    if (waited() < 1.5) return false;
    answers_are(["leave"], AirplayError.Ok, "iOS: disconnect");
    equal(airplay_screen_is_open(), false, "iOS: and it stays closed");
    equal(count_events(AirplayEvent.SessionEnded), 1, "iOS: SessionEnded");
    airplay_shutdown();
    clear();
    return true;
});

// ----------------------------------------------------------------------------------------- in a browser: Safari's mock
step(function()
{
    if (!web) return true;
    mock = string_pos("airplay_mock=1", parameter_string(1) + parameter_string(2) + parameter_string(0)) > 0;
    if (!mock)
    {
        skip("Safari's code: open the page with ?airplay_mock=1");
        if (!airplay_is_supported()) equal(airplay_init(), AirplayError.PlatformMissing, "this browser has no AirPlay");
        return true;
    }
    equal(airplay_init({}, listen), AirplayError.Ok, "mock: init");
    check(!airplay_has(AirplayFeature.Screen) && !airplay_has(AirplayFeature.DeviceList) && airplay_has(AirplayFeature.Media), "mock: a browser has media only");
    equal(airplay_screen_open({}, answer("open")), AirplayError.NotSupported, "mock: no second screen");
    equal(airplay_button_show(100, 100, 64, 64), AirplayError.Ok, "mock: button");
    airplay_discovery_start();
    airplay_media_play(answer("early"));
    airplay_media_load("https://example.com/missing.mp4", {}, answer("missing"));
    return true;
});
step(function()
{
    if (!mock) return true;
    if (waited() < 0.6) return false;
    answers_are(["open"], AirplayError.NotSupported, "mock");
    answers_are(["early"], AirplayError.NoMedia, "mock");
    answers_are(["missing"], AirplayError.MediaError, "mock");
    equal(airplay_get_state(), AirplayState.Available, "mock: a TV is there");
    airplay_button_hide();
    clear();
    airplay_media_load("https://example.com/a.mp4", { title: "Film", position: 5 }, answer("load"));
    airplay_picker_show();
    return true;
});
step(function()
{
    if (!mock) return true;
    if (waited() < 0.6) return false;
    answers_are(["load"], AirplayError.Ok, "mock");
    equal(airplay_is_connected(), true, "mock: the film is on the TV");
    equal(count_events(AirplayEvent.SessionStarted), 1, "mock: SessionStarted");
    var _m = airplay_media_get_status();
    check(_m.state == AirplayMedia.Playing && _m.duration == 60 && _m.title == "Film" && _m.position >= 5 && _m.position <= 5.1 + real_time(), "mock: playing " + string(_m));
    clear();
    airplay_media_pause(answer("pause"));
    airplay_media_seek(30, answer("seek"));
    airplay_volume_set(0.2, answer("volume"));
    airplay_mute_set(true, answer("mute"));
    return true;
});
step(function()
{
    if (!mock) return true;
    if (waited() < 0.5) return false;
    answers_are(["pause", "seek", "volume", "mute"], AirplayError.Ok, "mock");
    near(airplay_media_get_status().position, 30, 0.01, "mock: position after seek");
    check(abs(airplay_volume_get() - 0.2) < 0.001 && airplay_mute_get(), "mock: volume and mute");
    clear();
    airplay_picker_show();
    return true;
});
step(function()
{
    if (!mock) return true;
    if (waited() < 0.5) return false;
    equal(count_events(AirplayEvent.SessionEnded), 1, "mock: SessionEnded");
    airplay_media_stop(answer("stop"));
    airplay_shutdown();
    equal(airplay_get_state(), AirplayState.NotReady, "mock: shutdown");
    return true;
});
// the demo itself, on the simulated TV, for a picture
step(function()
{
    if (!TV_AUTOTEST) return true;
    if (fresh) { obj_tv_app.start(true); obj_tv_app.current().picker_show(); }
    if (!obj_tv_app.connected() && waited() < 3) return false;
    equal(obj_tv_app.connected(), true, "the demo connects");
    return true;
});
