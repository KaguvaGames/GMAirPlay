// GMAirPlay for HTML5: AirPlay of Safari (iPhone, iPad, Mac). A web page gets no second screen from Apple: only a video or
// music can play on the TV, through a <video> element and Safari's own list of TVs.
//
// Test mock: with ?airplay_mock=1 in the page's address a fake of Safari's functions and of the player is used (the end of this
// file), so the code can be tested in any browser. Nothing reaches the network.
//
// Arguments: __airplay_start gets an ExtensionCore buffer (u32 length + text + NUL, then the callback's u64 handle), the
// others plain values. Events are queued as packets and fetched by ExtensionCore once a frame.

(function () {
    "use strict";

    // AirplayError
    var OK = 0, NOT_SUPPORTED = -2, INVALID_ARGUMENT = -3, MEDIA_ERROR = -12, NO_MEDIA = -13, PLATFORM_MISSING = -14, SDK_ERROR = -100;
    // AirplayMedia
    var M_NONE = 0, M_LOADING = 1, M_PLAYING = 2, M_PAUSED = 3, M_BUFFERING = 4, M_ENDED = 5, M_FAILED = 6;

    var mocked = /[?&]airplay_mock=1/.test(location.search);
    var st = { queue: [], handle: null, running: false, video: null, loading: 0, state: M_NONE, title: "", url: "", looking: false, button: null };

    // ---------------------------------------------------------------------------------------------------------- events

    function packet(handle, command, text) {
        var bytes = [];
        function u32(x) { bytes.push(x & 255, (x >>> 8) & 255, (x >>> 16) & 255, (x >>> 24) & 255); }
        u32(handle.lo); u32(handle.hi);
        bytes.push(command);
        if (command === 1) {                    // call with one argument: array (254) of 1, string (11)
            var t = new TextEncoder().encode(text);
            bytes.push(254, 1, 0, 11);
            u32(t.length);
            var head = new Uint8Array(bytes.length + t.length + 1);
            head.set(bytes); head.set(t, bytes.length);
            return head;
        }
        return new Uint8Array(bytes);
    }
    function emit(event) { if (st.handle) st.queue.push(packet(st.handle, 1, JSON.stringify(event))); }
    function answer(rid, code, error) { if (rid) emit({ e: "response", rid: rid, code: code, error: error || "", sdk: 0 }); }

    // ----------------------------------------------------------------------------------------------------------- media

    function supported() { return mocked || !!(window.WebKitPlaybackTargetAvailabilityEvent && window.HTMLVideoElement && HTMLVideoElement.prototype.webkitShowPlaybackTargetPicker); }

    // One element for everything. It plays without a picture here: the picture is for the TV
    function video() {
        if (st.video) return st.video;
        var v = st.video = mocked ? new MockVideo() : document.createElement("video");
        if (!mocked) {
            v.setAttribute("x-webkit-airplay", "allow");
            v.setAttribute("playsinline", "");
            v.style.cssText = "position:fixed;width:1px;height:1px;left:0;top:0;opacity:0.01;pointer-events:none";
            document.body.appendChild(v);
        }
        v.addEventListener("playing", function () { tell(M_PLAYING); });
        v.addEventListener("pause", function () { if (!v.ended) tell(M_PAUSED); });
        v.addEventListener("waiting", function () { tell(M_BUFFERING); });
        v.addEventListener("ended", function () { tell(M_ENDED); });
        v.addEventListener("volumechange", volume);
        v.addEventListener("error", function () {
            if (!st.url) return;
            tell(M_FAILED, "the browser could not play it");
            loaded(MEDIA_ERROR, "the browser could not play it");
        });
        v.addEventListener("canplay", function () {
            if (!st.loading) return;
            var rid = st.loading;
            if (!st.autoplay) { tell(M_PAUSED); loaded(OK); return; }
            Promise.resolve(v.play()).then(function () { if (st.loading === rid) loaded(OK); },
                function () { if (st.loading === rid) { tell(M_PAUSED); loaded(MEDIA_ERROR, "the browser plays sound only after a tap: load it in the step of a tap"); } });
        });
        v.addEventListener("webkitplaybacktargetavailabilitychanged", found);
        v.addEventListener("webkitcurrentplaybacktargetiswirelesschanged", function () {
            emit({ e: "route", on: !!v.webkitCurrentPlaybackTargetIsWireless, name: "AirPlay" });   // Safari does not tell which
        });
        return v;
    }
    function found(e) { if (st.looking) emit({ e: "found", on: e.availability === "available" }); }
    function loaded(code, error) {
        var rid = st.loading;
        st.loading = 0;
        answer(rid, code, error);
    }
    function tell(state, error) {
        var v = st.video, d = v && isFinite(v.duration) ? v.duration : 0;
        if (!st.url && state !== M_NONE) return;
        st.state = state;
        emit({ e: "media", state: state, position: state === M_NONE ? 0 : v.currentTime || 0, duration: state === M_NONE ? 0 : d, url: st.url, title: st.title, error: error || "" });
    }
    function volume() { if (st.video) emit({ e: "volume", level: st.video.volume, muted: !!st.video.muted }); }

    function unload() {
        if (!st.video) return;
        if (st.loading) loaded(MEDIA_ERROR, "replaced by something newer");
        st.url = st.title = "";
        st.video.pause();
        st.video.removeAttribute("src");
        st.video.load();
        tell(M_NONE);
    }

    function load(rid, p) {
        var v = video();
        if (st.loading) loaded(MEDIA_ERROR, "replaced by something newer");
        st.url = p.url;
        st.title = p.title;
        st.loading = rid;
        st.autoplay = p.autoplay;
        v.src = p.url + (p.position > 0 ? "#t=" + p.position : "");
        tell(M_LOADING);
        v.load();
    }

    function stop() {
        hideButton();
        unload();
        if (st.video && st.video.remove) st.video.remove();
        st.video = null;
        st.looking = st.running = false;
    }

    // -------------------------------------------------------------------------------------------------- AirPlay's button

    function canvas() { return document.getElementById("canvas") || document.querySelector("canvas"); }
    function pick() { video().webkitShowPlaybackTargetPicker(); }

    // Safari gives a page no ready button, so this is the well-known sign: a screen with a triangle
    function showButton(p) {
        if (!st.button) {
            st.button = document.createElement("button");
            st.button.id = "gmairplay_button";
            st.button.setAttribute("aria-label", "AirPlay");
            st.button.style.cssText = "position:fixed;z-index:10;border:0;background:none;padding:0;cursor:pointer";
            st.button.innerHTML = '<svg viewBox="0 0 24 24" width="100%" height="100%" fill="#fff"><path d="M4 4h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2h-2.5l-1.6-2H20V6H4v10h4.100l-1.600 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z"/><path d="M12 14l5.500 7h-11z"/></svg>';
            st.button.onclick = pick;
            document.body.appendChild(st.button);
        }
        var r = canvas().getBoundingClientRect(), s = st.button.style;
        s.left = r.left + p.left * r.width + "px";
        s.top = r.top + p.top * r.height + "px";
        s.width = p.width * r.width + "px";
        s.height = p.height * r.height + "px";
    }
    function hideButton() {
        if (st.button) st.button.remove();
        st.button = null;
    }

    // --------------------------------------------------------------------------------------------------------- commands

    function command(rid, name, p) {
        if (!st.running) return NOT_SUPPORTED;
        var v = video();
        if (/^media_/.test(name) && name !== "media_load" && !st.url) { answer(rid, NO_MEDIA, "nothing is loaded"); return OK; }
        switch (name) {
            case "picker": pick(); break;
            case "button": showButton(p); break;
            case "button_hide": hideButton(); break;
            // Safari looks for TVs as long as somebody listens
            case "discovery_start": st.looking = true; if (mocked) v.look(); break;
            case "discovery_stop": st.looking = false; emit({ e: "found", on: false }); break;
            case "disconnect": if (p.stop) unload(); break;
            case "volume": v.volume = p.level; break;
            case "mute": v.muted = p.on; break;
            case "media_load": load(rid, p); return OK;     // answered when it can play
            case "media_play":
                Promise.resolve(v.play()).then(function () { answer(rid, OK); }, function (e) { answer(rid, MEDIA_ERROR, String(e && e.message || e)); });
                return OK;
            case "media_pause": v.pause(); break;
            case "media_seek": v.currentTime = p.position; tell(v.paused ? M_PAUSED : M_PLAYING); break;
            case "media_stop": unload(); break;
            default: return NOT_SUPPORTED;                  // a second screen
        }
        answer(rid, OK);
        return OK;
    }

    // ---------------------------------------------------------------------------------------------------- raw functions

    function bufferOf(p) { return p instanceof ArrayBuffer ? p : p && p.buffer instanceof ArrayBuffer ? p.buffer : null; }
    function release() {
        if (st.handle) st.queue.push(packet(st.handle, 2));
        st.handle = null;
    }
    var api = {};

    api.__EXT_NATIVE____airplay_get_platform = function () { return mocked ? "Safari (mock)" : "Safari"; };
    api.__EXT_NATIVE____airplay_is_supported = function () { return supported() ? 1 : 0; };
    api.__EXT_NATIVE____airplay_start = function (args) {
        var ab = bufferOf(args);
        if (!ab) return SDK_ERROR;
        if (!supported()) return PLATFORM_MISSING;
        var v = new DataView(ab), n = v.getUint32(0, true), at = 4 + n + 1;
        release();
        st.handle = { lo: v.getUint32(at, true), hi: v.getUint32(at + 4, true) };
        st.running = true;
        return OK;
    };
    api.__EXT_NATIVE____airplay_command = function (rid, name, data) {
        try { return command(+rid, name, JSON.parse(data)); }
        catch (e) { console.error("GMAirPlay: " + name + ": " + e); return SDK_ERROR; }
    };
    api.__EXT_NATIVE____airplay_stop = function () { stop(); release(); return OK; };
    api.__EXT_NATIVE____airplay_submit = function () { return NOT_SUPPORTED; };

    // ExtensionCore asks every frame: [254, u16 count, packets...]. What does not fit waits for the next frame; a packet
    // larger than the whole buffer answers -size, and ExtensionCore comes back with a larger one.
    api.__EXT_NATIVE__GMAirPlay_invocation_handler = function (p, size) {
        if (st.queue.length === 0) return 0;
        var ab = bufferOf(p);
        if (!ab) return 0;
        var room = Math.min(size, ab.byteLength), count = 0, need = 3;
        while (count < st.queue.length && need + st.queue[count].length <= room) need += st.queue[count++].length;
        if (count === 0) return -st.queue[0].length;
        var u8 = new Uint8Array(ab), at = 3;
        u8[0] = 254; u8[1] = count & 255; u8[2] = count >>> 8;
        for (var k = 0; k < count; k++) { u8.set(st.queue[k], at); at += st.queue[k].length; }
        st.queue.splice(0, count);
        return need;
    };

    for (var f in api) window[f] = api[f];       // GameMaker calls extension functions as globals

    // ------------------------------------------------------------------------------------------------------------ mock

    // Plays nothing, but tells the same things in the same order as Safari's <video>: 60 seconds long, addresses with "missing"
    // in them fail, and the list of TVs takes "the TV" at once, or leaves it the next time.
    function MockVideo() { this.map = {}; this.at = 0; this.since = 0; this.paused = true; this.ended = false; this.duration = NaN; this.level = 1; this.mute = false; this.webkitCurrentPlaybackTargetIsWireless = false; }
    MockVideo.prototype = {
        addEventListener: function (t, f) { (this.map[t] = this.map[t] || []).push(f); },
        fire: function (t, e) { var me = this; setTimeout(function () { (me.map[t] || []).forEach(function (f) { f(e || {}); }); }, 20); },
        removeAttribute: function () { this.src = ""; },
        load: function () {
            this.paused = true; this.ended = false; this.at = 0; this.duration = NaN;
            if (!this.src) return;
            if (/missing/.test(this.src)) { this.fire("error"); return; }
            this.at = +(this.src.split("#t=")[1] || 0);
            this.duration = 60;
            this.fire("canplay");
        },
        play: function () { this.paused = false; this.since = Date.now(); this.fire("playing"); return Promise.resolve(); },
        pause: function () { if (this.paused) return; this.at = this.currentTime; this.paused = true; this.fire("pause"); },
        look: function () { this.fire("webkitplaybacktargetavailabilitychanged", { availability: "available" }); },
        webkitShowPlaybackTargetPicker: function () {
            this.webkitCurrentPlaybackTargetIsWireless = !this.webkitCurrentPlaybackTargetIsWireless;
            this.fire("webkitcurrentplaybacktargetiswirelesschanged");
        },
        get currentTime() { return this.paused ? this.at : Math.min(60, this.at + (Date.now() - this.since) / 1000); },
        set currentTime(t) { this.at = t; this.since = Date.now(); },
        get volume() { return this.level; }, set volume(x) { this.level = x; this.fire("volumechange"); },
        get muted() { return this.mute; }, set muted(x) { this.mute = x; this.fire("volumechange"); }
    };
})();
