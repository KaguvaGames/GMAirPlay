// The TVs this demo knows, as structs of functions, so that the rest of the demo does not care which one it talks to.
// A game with both extensions returns both: [tv_backend_chromecast(), tv_backend_airplay()]. Functions, events and values have
// the same names and numbers in GMChromecast and GMAirPlay.

function tv_backends() { return [tv_backend_airplay()]; }

function tv_backend_airplay() {
    return {
        name: "AirPlay", version: airplay_get_version, last_error: airplay_last_error,
        start: airplay_init, stop: airplay_shutdown, is_supported: airplay_is_supported, has: airplay_has,
        get_state: airplay_get_state, get_device: airplay_get_device,
        // the real picker only moves the film; the simulated player turns on screen mirroring instead
        picker_show: function() { return airplay_simulation_is_enabled() ? airplay_simulation_set_connection(true) : airplay_picker_show(); },
        button_show: airplay_button_show, button_hide: airplay_button_hide,
        discovery_start: airplay_discovery_start, devices_get: airplay_devices_get,
        connect: function(_device_id, _callback = undefined) { return airplay_screen_open({ device_id: _device_id }, _callback); },
        disconnect: airplay_disconnect,
        message_send: undefined,        // Chromecast: the receiver page draws the board from data
        screen_begin: airplay_screen_begin, screen_end: airplay_screen_end, picture: airplay_simulation_get_surface, media_first: true,
        media_load: airplay_media_load, media_play: airplay_media_play, media_pause: airplay_media_pause, media_stop: airplay_media_stop,
        media_seek: airplay_media_seek, media_get_status: airplay_media_get_status,
        volume_set: airplay_volume_set, volume_get: airplay_volume_get,
        simulated: airplay_simulation_is_enabled, page_open: undefined
    };
}
