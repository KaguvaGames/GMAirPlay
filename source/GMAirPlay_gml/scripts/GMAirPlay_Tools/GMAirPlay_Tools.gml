// GMAirPlay: use a TV with AirPlay as the game's second screen. This script is the public API; docs/GMAirPlay.md explains it.
//
// What Apple allows, in short: the player turns on screen mirroring in the Control Center (a game can't), and then the game
// has a second screen to draw on (airplay_screen_*); Apple's route picker sends video and music to a TV (airplay_media_*).
//
// Every function can be called on every platform. Functions that can fail return an AirplayError at once (Ok = accepted);
// those with a callback call it exactly once, on a later frame, with
//     { success, code (AirplayError), error (text, "" on success), sdk_code (the system's own number, or 0) }
// Everything else that happens comes as an event to the function given to airplay_init or airplay_set_listener.
//
// GMChromecast has the same functions, events and values with the prefix chromecast_.

#macro GMAIRPLAY_VERSION "1.0.0"
#macro AIRPLAY_TIMEOUT 30

/// @ignore
function __airplay_data() {
    static _d = {
        has_native: os_browser != browser_not_a_browser || os_type == os_macosx || os_type == os_ios,
        ready: false,
        epoch: 0,               // one per airplay_init, so that late answers are ignored
        listener: undefined,
        early: [],              // events from before there was a listener
        last_error: "",
        requests: [],           // { rid, callback, name, timer }
        next_request: 1,
        session: 0,             // 0 none, 2 connected
        found: false,           // a TV is in reach
        screen: undefined,      // the second screen while the game's window is on it
        route: undefined,       // the TV that plays the video
        surface: -1,            // what airplay_screen_begin draws on
        drawing: false,
        state: 0,
        devices: [],
        device: undefined,
        volume: 1,
        muted: false,
        media: undefined,
        media_time: 0,
        sim: undefined
    };
    return _d;
}

/// @ignore
function __airplay_fail(_code, _text) {
    __airplay_data().last_error = _text;
    return _code;
}

/// @ignore
function __airplay_emit(_type, _event) {
    var _d = __airplay_data();
    _event.type = _type;
    var _listener = _d.listener;
    if (_listener != undefined) _listener(_event);
    else if (array_length(_d.early) < 64) array_push(_d.early, _event);
}

/// @ignore
/// Registers a request; its callback is answered by __airplay_answer, the time limit or airplay_shutdown
function __airplay_request(_name, _callback, _seconds) {
    var _d = __airplay_data();
    var _r = { rid: _d.next_request++, callback: _callback, name: _name, timer: undefined };
    _r.timer = call_later(_seconds, time_source_units_seconds, method({ rid: _r.rid, name: _name, seconds: _seconds }, function() {
        __airplay_answer(rid, AirplayError.Timeout, name + ": no answer in " + string(seconds) + " seconds", 0, true);
    }));
    array_push(_d.requests, _r);
    return _r.rid;
}

/// @ignore
function __airplay_answer(_rid, _code, _error = "", _sdk_code = 0, _from_timer = false) {
    var _d = __airplay_data();
    for (var _i = 0; _i < array_length(_d.requests); _i++) {
        var _r = _d.requests[_i];
        if (_r.rid != _rid) continue;
        array_delete(_d.requests, _i, 1);
        if (!_from_timer) call_cancel(_r.timer);
        if (_code != AirplayError.Ok) _d.last_error = _error;
        var _callback = _r.callback;
        if (is_callable(_callback)) _callback({ success: _code == AirplayError.Ok, code: _code, error: _error, sdk_code: _sdk_code });
        return true;
    }
    return false;
}

/// @ignore
/// A call that can't be carried out: the callback still gets its one answer, on the next frame
function __airplay_refuse(_code, _text, _callback) {
    if (is_callable(_callback)) {
        call_later(1, time_source_units_frames, method({ callback: _callback, code: _code, text: _text }, function() {
            var _f = callback;
            _f({ success: false, code: code, error: text, sdk_code: 0 });
        }));
    }
    return __airplay_fail(_code, _text);
}

/// @ignore
/// Hands a command to the platform or to the simulated TV
function __airplay_hand_over(_rid, _name, _params) {
    if (__airplay_data().sim != undefined) {
        __airplay_sim_command(_rid, _name, _params);
        return;
    }
    var _code = __airplay_command(_rid, _name, json_stringify(_params));
    if (_code < 0) {
        call_later(1, time_source_units_frames, method({ rid: _rid, code: _code, name: _name }, function() {
            __airplay_answer(rid, code, name + " is not possible here");
        }));
    }
}

/// @ignore
function __airplay_do(_name, _params, _callback, _seconds = AIRPLAY_TIMEOUT) {
    __airplay_hand_over(__airplay_request(_name, _callback, _seconds), _name, _params);
    return AirplayError.Ok;
}

/// @ignore
function __airplay_guard(_connected) {
    var _d = __airplay_data();
    if (!_d.ready) return __airplay_fail(AirplayError.NotInitialized, "call airplay_init first");
    if (_connected && _d.session != 2) return __airplay_fail(AirplayError.NotConnected, "there is no TV connected");
    return AirplayError.Ok;
}

/// @ignore
function __airplay_update_state() {
    var _d = __airplay_data();
    var _new = AirplayState.NotReady;
    if (_d.ready) {
        switch (_d.session) {
            case 2: _new = AirplayState.Connected; break;
            default: _new = _d.found || array_length(_d.devices) > 0 ? AirplayState.Available : AirplayState.NoDevices;
        }
    }
    if (_new == _d.state) return;
    var _old = _d.state;
    _d.state = _new;
    __airplay_emit(AirplayEvent.StateChanged, { state: _new, previous: _old });
}

/// @ignore
function __airplay_clear() {
    var _d = __airplay_data();
    _d.session = 0;
    _d.found = false;
    _d.devices = [];
    _d.device = undefined;
    _d.screen = undefined;
    _d.route = undefined;
    _d.media = undefined;
    _d.volume = 1;
    _d.muted = false;
}

/// @ignore
function __airplay_no_media() {
    return { state: AirplayMedia.None, position: 0, duration: 0, url: "", title: "", error: "" };
}

/// @ignore
/// Everything a platform or the simulated TV reports ends up here
function __airplay_event(_e) {
    var _d = __airplay_data();
    if (!_d.ready) return;
    switch (_e.e) {
        case "response":
            __airplay_answer(_e.rid, _e.code, _e[$ "error"] ?? "", _e[$ "sdk"] ?? 0);
            break;
        case "found":
            _d.found = bool(_e.on);
            __airplay_update_state();
            break;
        case "devices":
            _d.devices = _e.devices;
            __airplay_update_state();
            __airplay_emit(AirplayEvent.DevicesChanged, { devices: variable_clone(_d.devices) });
            break;
        case "screen":
            __airplay_link("screen", _e.on ? { device_id: _e.device_id, name: _e.name, model: "", width: _e.w, height: _e.h, scale: _e.scale, hz: _e.hz } : undefined);
            break;
        case "route":
            __airplay_link("route", _e.on ? { device_id: "route", name: _e.name, model: "" } : undefined);
            break;
        case "media":
            _d.media = { state: _e.state, position: _e.position, duration: _e.duration, url: _e.url, title: _e.title, error: _e[$ "error"] ?? "" };
            _d.media_time = current_time;
            __airplay_emit(AirplayEvent.MediaStatus, { status: airplay_media_get_status() });
            break;
        case "volume":
            if (_d.volume == _e.level && _d.muted == bool(_e.muted)) break;
            _d.volume = _e.level;
            _d.muted = bool(_e.muted);
            __airplay_emit(AirplayEvent.VolumeChanged, { volume: _d.volume, muted: _d.muted });
            break;
    }
}

/// @ignore
/// A session is: the game's window is on a second screen, or a TV plays the game's video, or both
function __airplay_link(_what, _device) {
    var _d = __airplay_data();
    var _old = _d[$ _what];
    if (_old == undefined && _device == undefined) return;
    var _before = _d.screen ?? _d.route;
    _d[$ _what] = _device;
    var _now = _d.screen ?? _d.route;
    _d.session = _now != undefined ? 2 : 0;
    _d.device = _now == undefined ? undefined : { device_id: _now.device_id, name: _now.name, model: _now.model };
    __airplay_update_state();
    if (_before == undefined) __airplay_emit(AirplayEvent.SessionStarted, { device: airplay_get_device() });
    if (_what == "screen") {
        if (_device != undefined) __airplay_emit(AirplayEvent.ScreenConnected, { screen: airplay_screen_get() });
        else __airplay_emit(AirplayEvent.ScreenDisconnected, {});
    }
    if (_now == undefined) {
        __airplay_free_surface();
        __airplay_emit(AirplayEvent.SessionEnded, { device: { device_id: _before.device_id, name: _before.name, model: _before.model }, code: AirplayError.Ok, error: "", sdk_code: 0 });
    }
}

/// @ignore
function __airplay_free_surface() {
    var _d = __airplay_data();
    if (_d.surface != -1 && surface_exists(_d.surface)) surface_free(_d.surface);
    _d.surface = -1;
}

// ---------------------------------------------------------------------------------------------------------------------
// Start and stop
// ---------------------------------------------------------------------------------------------------------------------

/// @function airplay_init([options], [on_event])
/// @description Starts GMAirPlay. Call it once, early. When the player mirrors the device to a TV, the game gets a window on it.
/// @param {Struct} [options]
///   auto_open   open the second window by itself as soon as there is a second screen. Default: true on iOS, false on macOS,
///               where a second screen may just be the player's other monitor
///   simulate    true: use the simulated TV instead of AirPlay (default false)
/// @param {Function} [on_event] function(event); see AirplayEvent
/// @returns {Real} AirplayError
function airplay_init(_options = {}, _on_event = undefined) {
    var _d = __airplay_data();
    if (_d.ready) return __airplay_fail(AirplayError.AlreadyInitialized, "airplay_init was already called");
    var _simulate = bool(_options[$ "simulate"] ?? false);
    if (!_simulate && !airplay_is_supported()) {
        if (os_browser != browser_not_a_browser) return __airplay_fail(AirplayError.PlatformMissing, "this browser has no AirPlay: only Safari has it");
        return __airplay_fail(AirplayError.NotSupported, "there is no AirPlay on this platform: use { simulate: true } to build and test here");
    }
    if (is_callable(_on_event)) _d.listener = _on_event;
    _d.ready = true;
    _d.epoch++;
    __airplay_clear();
    if (_simulate) __airplay_sim_start();
    else {
        var _json = json_stringify({ auto_open: bool(_options[$ "auto_open"] ?? (os_type == os_ios)) });
        var _code = __airplay_start(_json, __airplay_receiver());
        if (_code != AirplayError.Ok) {
            _d.ready = false;
            return __airplay_fail(_code, "AirPlay could not be started");
        }
    }
    __airplay_update_state();
    return AirplayError.Ok;
}

/// @ignore
/// The one callback the platform gets
function __airplay_receiver() {
    return method({ epoch: __airplay_data().epoch }, function(_text) {
        if (epoch == __airplay_data().epoch) __airplay_event(json_parse(_text));
    });
}

/// @function airplay_shutdown()
/// @description Closes the second window, stops the media and stops. Callbacks that still wait get Cancelled.
function airplay_shutdown() {
    var _d = __airplay_data();
    if (!_d.ready) return;
    if (_d.sim != undefined) __airplay_sim_stop();
    else __airplay_stop();
    for (var _i = 0; _i < 1000 && array_length(_d.requests) > 0; _i++)
        __airplay_answer(_d.requests[0].rid, AirplayError.Cancelled, "airplay_shutdown was called");
    _d.ready = false;
    _d.epoch++;
    __airplay_free_surface();
    __airplay_clear();
    __airplay_update_state();
}

/// @function airplay_is_initialized()
/// @returns {Bool}
function airplay_is_initialized() { return __airplay_data().ready; }

/// @function airplay_is_supported()
/// @description iOS, macOS, and Safari. Elsewhere only the simulated TV.
/// @returns {Bool}
function airplay_is_supported() { return __airplay_data().has_native && __airplay_is_supported(); }

/// @function airplay_get_features()
/// @returns {Real} AirplayFeature flags
function airplay_get_features() {
    var _sim = __airplay_data().sim != undefined;
    if (!_sim && !airplay_is_supported()) return 0;
    var _all = AirplayFeature.Picker | AirplayFeature.Media | AirplayFeature.Volume;
    if (_sim || os_browser == browser_not_a_browser) _all |= AirplayFeature.DeviceList | AirplayFeature.Screen;
    return _all;
}

/// @function airplay_has(feature)
/// @param {Real} feature AirplayFeature
/// @returns {Bool}
function airplay_has(_feature) { return (airplay_get_features() & _feature) == _feature; }

/// @function airplay_get_version()
/// @returns {String} for example "GMAirPlay 1.0.0 (iOS 27.2)"
function airplay_get_version() {
    var _d = __airplay_data();
    return "GMAirPlay " + GMAIRPLAY_VERSION + " (" + (_d.sim != undefined ? "simulated TV" : (_d.has_native ? __airplay_get_platform() : "no AirPlay here")) + ")";
}

/// @function airplay_last_error()
/// @returns {String} why the last call that failed did
function airplay_last_error() { return __airplay_data().last_error; }

/// @function airplay_set_listener(on_event)
/// @param {Function} on_event function(event), or undefined. Events from before the first listener are kept (64) and come at once
function airplay_set_listener(_on_event) {
    var _d = __airplay_data(), _early = _d.early;
    _d.listener = is_callable(_on_event) ? _on_event : undefined;
    _d.early = [];
    if (_d.listener == undefined) return;
    for (var _i = 0; _i < array_length(_early); _i++) _on_event(_early[_i]);
}

// ---------------------------------------------------------------------------------------------------------------------
// Finding and choosing a TV
// ---------------------------------------------------------------------------------------------------------------------

/// @function airplay_get_state()
/// @returns {Real} AirplayState
function airplay_get_state() { return __airplay_data().state; }

/// @function airplay_is_connected()
/// @returns {Bool}
function airplay_is_connected() { return __airplay_data().state == AirplayState.Connected; }

/// @function airplay_get_device()
/// @returns {Struct, Undefined} the TV of the session: { device_id, name, model }. Apple tells a game only the name, and not always
function airplay_get_device() {
    var _d = __airplay_data();
    return _d.device == undefined ? undefined : variable_clone(_d.device);
}

/// @function airplay_discovery_start()
/// @description Finds out whether there is anything to play video on in the network: the state becomes Available. It costs
///   battery: start it on the page with the AirPlay button and stop it after. Which TVs there are, only the player sees.
/// @returns {Real} AirplayError
function airplay_discovery_start() {
    var _g = __airplay_guard(false);
    return _g != AirplayError.Ok ? _g : __airplay_do("discovery_start", {}, undefined);
}

/// @function airplay_discovery_stop()
/// @returns {Real} AirplayError
function airplay_discovery_stop() {
    var _g = __airplay_guard(false);
    return _g != AirplayError.Ok ? _g : __airplay_do("discovery_stop", {}, undefined);
}

/// @function airplay_devices_get()
/// @returns {Array<Struct>} the second screens connected to this device: { device_id, name, model }. On macOS also monitors
///   on a cable. TVs in the network are not in it: Apple keeps that list to itself.
function airplay_devices_get() { return variable_clone(__airplay_data().devices); }

/// @function airplay_picker_show()
/// @description Opens Apple's list of TVs and speakers for the game's video and music. In Safari, call it in the step of a tap
///   or click. It can't start screen mirroring: that is in the Control Center.
/// @returns {Real} AirplayError
function airplay_picker_show() {
    var _g = __airplay_guard(false);
    return _g != AirplayError.Ok ? _g : __airplay_do("picker", {}, undefined, 3600);
}

/// @function airplay_button_show(x, y, width, height)
/// @description Shows Apple's own AirPlay button over the game, at a place in the GUI layer; a tap on it opens the list of
///   airplay_picker_show. Call it again to move it.
/// @returns {Real} AirplayError
function airplay_button_show(_x, _y, _width, _height) {
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return _g;
    if (_width <= 0 || _height <= 0) return __airplay_fail(AirplayError.InvalidArgument, "the button needs a size");
    // as parts of the window (0 to 1), so that every platform can use its own units
    var _p = application_get_position(), _ww = max(1, window_get_width()), _wh = max(1, window_get_height());
    var _kx = (_p[2] - _p[0]) / max(1, display_get_gui_width()), _ky = (_p[3] - _p[1]) / max(1, display_get_gui_height());
    return __airplay_do("button", { left: (_p[0] + _x * _kx) / _ww, top: (_p[1] + _y * _ky) / _wh, width: _width * _kx / _ww, height: _height * _ky / _wh }, undefined);
}

/// @function airplay_button_hide()
/// @returns {Real} AirplayError
function airplay_button_hide() {
    var _g = __airplay_guard(false);
    return _g != AirplayError.Ok ? _g : __airplay_do("button_hide", {}, undefined);
}

/// @function airplay_disconnect([stop], [callback])
/// @description The game leaves the TV: its window on the second screen closes and its media stop. A mirrored TV then shows the
///   same as the phone again; mirroring itself ends only in the Control Center. airplay_screen_open goes back.
/// @param {Bool} [stop] false: the media play on
/// @param {Function} [callback]
/// @returns {Real} AirplayError
function airplay_disconnect(_stop = true, _callback = undefined) {
    var _d = __airplay_data();
    var _g = __airplay_guard(true);
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, _d.last_error, _callback);
    return __airplay_do("disconnect", { stop: bool(_stop) }, _callback);
}

// ---------------------------------------------------------------------------------------------------------------------
// The second screen: the TV shows a picture of its own, the phone another
// ---------------------------------------------------------------------------------------------------------------------

/// @function airplay_screen_open([options], [callback])
/// @description Opens the game's window on the second screen. Needed only after airplay_disconnect, or with auto_open off.
/// @param {Struct} [options]
///   device_id   which one of airplay_devices_get (default: the first)
///   windowed    true: an ordinary window on this screen, to test without a TV (macOS only)
/// @param {Function} [callback]
/// @returns {Real} AirplayError
function airplay_screen_open(_options = {}, _callback = undefined) {
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, __airplay_data().last_error, _callback);
    if (!airplay_has(AirplayFeature.Screen)) return __airplay_refuse(AirplayError.NotSupported, "a browser has no second screen", _callback);
    return __airplay_do("screen_open", { device_id: _options[$ "device_id"] ?? "", windowed: bool(_options[$ "windowed"] ?? false) }, _callback);
}

/// @function airplay_screen_close([callback])
/// @returns {Real} AirplayError
function airplay_screen_close(_callback = undefined) {
    var _g = __airplay_guard(false);
    if (_g == AirplayError.Ok && __airplay_data().screen == undefined) _g = __airplay_fail(AirplayError.NotConnected, "there is no second screen open");
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, __airplay_data().last_error, _callback);
    return __airplay_do("screen_close", {}, _callback);
}

/// @function airplay_screen_is_open()
/// @returns {Bool}
function airplay_screen_is_open() { return __airplay_data().screen != undefined; }

/// @function airplay_screen_get()
/// @returns {Struct, Undefined} { device_id, name, width, height (pixels), scale, hz }
function airplay_screen_get() {
    var _s = __airplay_data().screen;
    return _s == undefined ? undefined : { device_id: _s.device_id, name: _s.name, width: _s.width, height: _s.height, scale: _s.scale, hz: _s.hz };
}

/// @function airplay_screen_begin([max_height])
/// @description Starts drawing the TV's picture: until airplay_screen_end everything drawn goes to the TV, with (0, 0) at its
///   top left. In a draw event, best Post Draw. Returns undefined while there is no second screen: then draw nothing.
/// @param {Real} [max_height] a 4K TV needs no 4K picture: the size is halved until it fits (default 1080)
/// @returns {Struct, Undefined} { width, height } of the picture
function airplay_screen_begin(_max_height = 1080) {
    var _d = __airplay_data();
    if (_d.screen == undefined || _d.drawing) return undefined;
    var _w = _d.screen.width, _h = _d.screen.height;
    for (var _i = 0; _i < 4 && _h > _max_height; _i++) { _w = ceil(_w / 2); _h = ceil(_h / 2); }
    if (_d.surface != -1 && surface_exists(_d.surface) && (surface_get_width(_d.surface) != _w || surface_get_height(_d.surface) != _h)) surface_free(_d.surface);
    if (_d.surface == -1 || !surface_exists(_d.surface)) _d.surface = surface_create(_w, _h);
    if (!surface_set_target(_d.surface)) return undefined;
    _d.drawing = true;
    return { width: _w, height: _h };
}

/// @function airplay_screen_end()
/// @description Ends airplay_screen_begin and shows the picture on the TV
/// @returns {Real} AirplayError
function airplay_screen_end() {
    var _d = __airplay_data();
    if (!_d.drawing) return __airplay_fail(AirplayError.InvalidArgument, "airplay_screen_end without airplay_screen_begin");
    _d.drawing = false;
    draw_flush();   // GameMaker collects what it draws; it has to be on the surface before it is copied
    var _code = _d.sim != undefined ? AirplayError.Ok : __airplay_submit(surface_get_width(_d.surface), surface_get_height(_d.surface), 0);
    surface_reset_target();
    return _code == AirplayError.Ok ? _code : __airplay_fail(_code, "the picture could not be copied to the second screen");
}

/// @function airplay_screen_draw_surface(surface, [fit])
/// @description Shows a surface of the game on the TV. Instead of airplay_screen_begin and airplay_screen_end, when the game has
///   the picture already. Not between surface_set_target and surface_reset_target.
/// @param {Id.Surface} surface
/// @param {Real} [fit] 0 (default): whole picture with black bars, 1: fills the TV and cuts the edges, 2: stretched
/// @returns {Real} AirplayError
function airplay_screen_draw_surface(_surface, _fit = 0) {
    var _d = __airplay_data();
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return _g;
    if (_d.screen == undefined) return __airplay_fail(AirplayError.NotConnected, "there is no second screen open");
    if (!surface_exists(_surface)) return __airplay_fail(AirplayError.InvalidArgument, "the surface does not exist");
    var _w = surface_get_width(_surface), _h = surface_get_height(_surface);
    if (_d.sim != undefined) {
        if (_d.surface != -1 && surface_exists(_d.surface) && (surface_get_width(_d.surface) != _w || surface_get_height(_d.surface) != _h)) surface_free(_d.surface);
        if (_d.surface == -1 || !surface_exists(_d.surface)) _d.surface = surface_create(_w, _h);
        surface_copy(_d.surface, 0, 0, _surface);
        return AirplayError.Ok;
    }
    if (!surface_set_target(_surface)) return __airplay_fail(AirplayError.InvalidArgument, "the surface can't be used");
    var _code = __airplay_submit(_w, _h, clamp(floor(_fit), 0, 2));
    surface_reset_target();
    return _code == AirplayError.Ok ? _code : __airplay_fail(_code, "the picture could not be copied to the second screen");
}

// ---------------------------------------------------------------------------------------------------------------------
// Media
// ---------------------------------------------------------------------------------------------------------------------

/// @function airplay_media_load(url, [options], [callback])
/// @description Loads a video or a song. It plays on the TV the player chose with the AirPlay button or the picker, or over the
///   game's picture on the second screen; without a TV only its sound, on this device. The TV itself loads the address.
/// @param {String} url
/// @param {Struct} [options] title, autoplay (true), position (0, in seconds), live (false)
/// @param {Function} [callback]
/// @returns {Real} AirplayError
function airplay_media_load(_url, _options = {}, _callback = undefined) {
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, __airplay_data().last_error, _callback);
    if (!is_string(_url) || (string_pos("http://", _url) != 1 && string_pos("https://", _url) != 1))
        return __airplay_refuse(AirplayError.InvalidArgument, "the TV needs an http:// or https:// address", _callback);
    return __airplay_do("media_load", {
        url: _url, title: _options[$ "title"] ?? "",
        autoplay: bool(_options[$ "autoplay"] ?? true), position: max(0, _options[$ "position"] ?? 0), live: bool(_options[$ "live"] ?? false)
    }, _callback);
}

/// @ignore
function __airplay_media_command(_name, _params, _callback) {
    var _d = __airplay_data();
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, _d.last_error, _callback);
    if (_d.media == undefined || _d.media.state == AirplayMedia.None) return __airplay_refuse(AirplayError.NoMedia, "nothing is loaded", _callback);
    return __airplay_do(_name, _params, _callback);
}

/// @function airplay_media_play([callback])
/// @returns {Real} AirplayError
function airplay_media_play(_callback = undefined) { return __airplay_media_command("media_play", {}, _callback); }
/// @function airplay_media_pause([callback])
/// @returns {Real} AirplayError
function airplay_media_pause(_callback = undefined) { return __airplay_media_command("media_pause", {}, _callback); }
/// @function airplay_media_stop([callback])
/// @returns {Real} AirplayError
function airplay_media_stop(_callback = undefined) { return __airplay_media_command("media_stop", {}, _callback); }
/// @function airplay_media_seek(seconds, [callback])
/// @returns {Real} AirplayError
function airplay_media_seek(_seconds, _callback = undefined) { return __airplay_media_command("media_seek", { position: max(0, _seconds) }, _callback); }

/// @function airplay_media_get_status()
/// @returns {Struct} { state (AirplayMedia), position, duration (seconds; 0 = unknown or live), url, title, error }
function airplay_media_get_status() {
    var _d = __airplay_data();
    if (_d.media == undefined) return __airplay_no_media();
    var _m = variable_clone(_d.media);
    if (_m.state == AirplayMedia.Playing) {
        _m.position += (current_time - _d.media_time) / 1000;
        if (_m.duration > 0) _m.position = min(_m.position, _m.duration);
    }
    return _m;
}

// ---------------------------------------------------------------------------------------------------------------------
// Volume
// ---------------------------------------------------------------------------------------------------------------------

/// @function airplay_volume_set(volume, [callback])
/// @description The volume of the video or music of airplay_media_load, 0 to 1. Apple lets no game change the TV's own volume.
/// @returns {Real} AirplayError
function airplay_volume_set(_volume, _callback = undefined) {
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, __airplay_data().last_error, _callback);
    if (!is_numeric(_volume) || is_nan(_volume)) return __airplay_refuse(AirplayError.InvalidArgument, "volume is a number from 0 to 1", _callback);
    return __airplay_do("volume", { level: clamp(_volume, 0, 1) }, _callback);
}

/// @function airplay_volume_get()
/// @returns {Real} 0 to 1
function airplay_volume_get() { return __airplay_data().volume; }

/// @function airplay_mute_set(muted, [callback])
/// @returns {Real} AirplayError
function airplay_mute_set(_muted, _callback = undefined) {
    var _g = __airplay_guard(false);
    if (_g != AirplayError.Ok) return __airplay_refuse(_g, __airplay_data().last_error, _callback);
    return __airplay_do("mute", { on: bool(_muted) }, _callback);
}

/// @function airplay_mute_get()
/// @returns {Bool}
function airplay_mute_get() { return __airplay_data().muted; }

// ---------------------------------------------------------------------------------------------------------------------
// The simulated TV: airplay_init({ simulate: true }). Works on every platform, sends nothing into the network. Its picture is
// the surface airplay_simulation_get_surface.
// ---------------------------------------------------------------------------------------------------------------------

/// @function airplay_simulation_is_enabled()
/// @returns {Bool}
function airplay_simulation_is_enabled() { return __airplay_data().sim != undefined; }

/// @ignore
function __airplay_sim_guard(_connected) {
    var _d = __airplay_data();
    if (_d.sim == undefined) return __airplay_fail(AirplayError.NotInitialized, "the simulated TV is off");
    if (_connected && _d.session != 2) return __airplay_fail(AirplayError.NotConnected, "there is no TV connected");
    return AirplayError.Ok;
}

/// @function airplay_simulation_fail_next(code)
/// @description The next command fails with this AirplayError
/// @returns {Real} AirplayError
function airplay_simulation_fail_next(_code) {
    var _g = __airplay_sim_guard(false);
    if (_g == AirplayError.Ok) __airplay_data().sim.fail = _code;
    return _g;
}

/// @function airplay_simulation_set_connection(on)
/// @description true: the player turns on screen mirroring. false: the player turns it off, or the TV goes away
/// @returns {Real} AirplayError
function airplay_simulation_set_connection(_on) {
    var _g = __airplay_sim_guard(false);
    if (_g != AirplayError.Ok) return _g;
    var _sim = __airplay_data().sim;
    _sim.mirroring = bool(_on);
    __airplay_sim_post({ e: "devices", devices: _sim.mirroring ? [{ device_id: "sim:living-room", name: "Living room (simulated)", model: "Simulated TV" }] : [] });
    __airplay_sim_screen(_sim.mirroring);
    return _g;
}

/// @function airplay_simulation_get_surface()
/// @description The simulated TV's picture, to draw it somewhere in the game's window
/// @returns {Id.Surface} -1 while there is none
function airplay_simulation_get_surface() {
    var _d = __airplay_data();
    return _d.sim != undefined && _d.surface != -1 && surface_exists(_d.surface) ? _d.surface : -1;
}

/// @ignore
function __airplay_sim_screen(_on) {
    __airplay_sim_post({ e: "screen", on: _on, device_id: "sim:living-room", name: "Living room (simulated)", w: 1280, h: 720, scale: 1, hz: 60 });
}

/// @ignore
function __airplay_sim_start() {
    __airplay_data().sim = { mirroring: false, discovery: false, fail: 0, level: 1, muted: false, media: __airplay_no_media(), media_time: 0, media_timer: undefined };
}

/// @ignore
function __airplay_sim_stop() {
    var _d = __airplay_data();
    if (_d.sim.media_timer != undefined) call_cancel(_d.sim.media_timer);
    _d.sim = undefined;
}

/// @ignore
/// An event a moment later, like from a real TV
function __airplay_sim_post(_event, _seconds = 0.05) {
    call_later(_seconds, time_source_units_seconds, method({ event: _event, epoch: __airplay_data().epoch }, function() {
        if (epoch == __airplay_data().epoch) __airplay_event(event);
    }));
}

/// @ignore
function __airplay_sim_media_position() {
    var _sim = __airplay_data().sim;
    return min(_sim.media.duration, _sim.media.position + (_sim.media.state == AirplayMedia.Playing ? (current_time - _sim.media_time) / 1000 : 0));
}

/// @ignore
function __airplay_sim_media_set(_state, _position) {
    var _sim = __airplay_data().sim, _m = _sim.media;
    _m.state = _state;
    _m.position = _position;
    _sim.media_time = current_time;
    if (_sim.media_timer != undefined) call_cancel(_sim.media_timer);
    _sim.media_timer = undefined;
    if (_state == AirplayMedia.Playing) {
        _sim.media_timer = call_later(max(0.05, _m.duration - _position), time_source_units_seconds, function() {
            var _s = __airplay_data().sim;
            if (_s == undefined) return;
            _s.media_timer = undefined;
            __airplay_sim_media_set(AirplayMedia.Ended, _s.media.duration);
        });
    }
    __airplay_sim_post({ e: "media", state: _state, position: _position, duration: _m.duration, url: _m.url, title: _m.title }, 0.02);
}

/// @ignore
function __airplay_sim_command(_rid, _name, _p) {
    var _d = __airplay_data(), _sim = _d.sim;
    if (_sim.fail != 0) {
        var _code = _sim.fail;
        _sim.fail = 0;
        __airplay_sim_post({ e: "response", rid: _rid, code: _code, error: "simulated failure" });
        return;
    }
    switch (_name) {
        case "discovery_start": _sim.discovery = true; __airplay_sim_post({ e: "found", on: true }, 0.2); break;
        case "discovery_stop": _sim.discovery = false; __airplay_sim_post({ e: "found", on: false }); break;
        // there is no list to show: as if the player had tapped the TV. The same again leaves it
        case "picker": __airplay_sim_post({ e: "route", on: _d.route == undefined, name: "Living room (simulated)" }, 0.2); break;
        case "screen_open":
            if (!_sim.mirroring) {
                __airplay_sim_post({ e: "response", rid: _rid, code: AirplayError.DeviceNotFound, error: "there is no second screen: the player turns on screen mirroring in the Control Center" });
                return;
            }
            __airplay_sim_screen(true);
            break;
        case "screen_close": __airplay_sim_screen(false); break;
        case "disconnect":
            __airplay_sim_screen(false);
            if (_p.stop) {
                __airplay_sim_media_set(AirplayMedia.None, 0);
                _sim.media = __airplay_no_media();
            }
            __airplay_sim_post({ e: "route", on: false, name: "" });
            break;
        case "media_load":
            _sim.media = { state: AirplayMedia.Loading, position: _p.position, duration: 60, url: _p.url, title: _p.title };
            __airplay_sim_media_set(_p.autoplay ? AirplayMedia.Playing : AirplayMedia.Paused, min(_p.position, 60));
            break;
        case "media_play": __airplay_sim_media_set(AirplayMedia.Playing, _sim.media.state == AirplayMedia.Ended ? 0 : __airplay_sim_media_position()); break;
        case "media_pause": __airplay_sim_media_set(AirplayMedia.Paused, __airplay_sim_media_position()); break;
        case "media_seek": __airplay_sim_media_set(_sim.media.state == AirplayMedia.Ended ? AirplayMedia.Paused : _sim.media.state, min(_p.position, _sim.media.duration)); break;
        case "media_stop": __airplay_sim_media_set(AirplayMedia.None, 0); break;
        case "volume": _sim.level = _p.level; __airplay_sim_post({ e: "volume", level: _sim.level, muted: _sim.muted }); break;
        case "mute": _sim.muted = _p.on; __airplay_sim_post({ e: "volume", level: _sim.level, muted: _sim.muted }); break;
    }
    __airplay_sim_post({ e: "response", rid: _rid, code: AirplayError.Ok }, 0.06);
}
