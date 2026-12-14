// GMAirPlay on iOS and macOS: the commands of GMAirPlay_Tools over UIKit / AppKit, AVKit and AVFoundation.
//   second screen   UIScreen or NSScreen with a window of ours; its pictures go into an AVSampleBufferDisplayLayer
//   media           one AVPlayer with allowsExternalPlayback; AVRoutePickerView lets the player choose the TV
// Windows and players are only touched on the main thread; copying a surface happens on the game's thread, where its OpenGL
// context is. Answers and events go to GML as one JSON text each; the requests (one answer each, time limit) live there.
#import "native/GMAirPlayInternal_native.h"
#import "airplay_frame.h"
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <QuartzCore/QuartzCore.h>
#import <TargetConditionals.h>
#include <atomic>
#include <cmath>
#include <mutex>
#if TARGET_OS_IPHONE
#  import <UIKit/UIKit.h>
using Window = UIWindow;
#else
#  import <AppKit/AppKit.h>
using Window = NSWindow;
#endif
#if !__has_feature(objc_arc)
#  error GMAirPlay needs ARC
#endif

#pragma clang diagnostic ignored "-Wgnu-conditional-omitted-operand"
using gm::wire::GMFunction;

namespace {
enum : int { kOk = 0, kNotSupported = -2, kInvalidArgument = -3, kDeviceNotFound = -8, kMediaError = -12, kNoMedia = -13, kSdkError = -100 };
enum : int { kNone = 0, kLoading, kPlaying, kPaused, kBuffering, kEnded, kFailed };

std::mutex g_mx;
GMFunction g_event; // guarded by g_mx

void emit(NSDictionary* event) {
    GMFunction cb;
    {
        std::lock_guard<std::mutex> lock(g_mx);
        cb = g_event;
    }
    if (!cb) return;
    NSData* data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (data) cb.call(std::string(static_cast<const char*>(data.bytes), data.length)); // queued for the game
}

void answer(int rid, int code, NSString* error = @"", NSInteger sdk = 0) {
    if (rid) emit(@{@"e" : @"response", @"rid" : @(rid), @"code" : @(code), @"error" : error ?: @"", @"sdk" : @(sdk)});
}

void on_main(dispatch_block_t f) {
    if (NSThread.isMainThread) f();
    else dispatch_sync(dispatch_get_main_queue(), f);
}

double seconds(CMTime t) {
    const double s = CMTimeGetSeconds(t);
    return std::isfinite(s) && s > 0 ? s : 0;
}

#if TARGET_OS_IPHONE
UIWindow* game_window() {
    for (UIWindow* w in UIApplication.sharedApplication.windows)
        if (w.screen == UIScreen.mainScreen && w.rootViewController) return w;
    return UIApplication.sharedApplication.delegate.window;
}
#else
NSWindow* game_window(NSWindow* ours) {
    if (NSApp.mainWindow && NSApp.mainWindow != ours) return NSApp.mainWindow;
    for (NSWindow* w in NSApp.windows)
        if (w != ours && w.visible && w.contentView && w.frame.size.width > 100) return w;
    return nil;
}
#endif
} // namespace

// ---------------------------------------------------------------------------------------------------- the second window

// A black view with the game's pictures, and the video over them
#if TARGET_OS_IPHONE
@interface GMAirPlayView : UIView
#else
@interface GMAirPlayView : NSView
#endif
@property(nonatomic, strong) AVSampleBufferDisplayLayer* pictures;
@property(nonatomic, strong) AVPlayerLayer* video;
@end

@implementation GMAirPlayView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
#if TARGET_OS_IPHONE
    self.backgroundColor = UIColor.blackColor;
#else
    self.wantsLayer = YES;
    self.layer.backgroundColor = NSColor.blackColor.CGColor;
#endif
    self.pictures = [AVSampleBufferDisplayLayer layer];
    self.pictures.videoGravity = AVLayerVideoGravityResizeAspect;
    [self.layer addSublayer:self.pictures];
    [self place];
    return self;
}
- (void)place {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.pictures.frame = self.bounds;
    self.video.frame = self.bounds;
    [CATransaction commit];
}
#if TARGET_OS_IPHONE
- (void)layoutSubviews { [super layoutSubviews]; [self place]; }
#else
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size]; [self place]; }
#endif
- (void)showVideo:(AVPlayer*)player {
    [self.video removeFromSuperlayer];
    self.video = nil;
    if (!player) return;
    self.video = [AVPlayerLayer playerLayerWithPlayer:player];
    self.video.videoGravity = AVLayerVideoGravityResizeAspect;
    [self.layer addSublayer:self.video];
    [self place];
}
@end

#if TARGET_OS_IPHONE
@interface GMAirPlaySceneDelegate : UIResponder <UIWindowSceneDelegate> // for games with scenes, see watchScenes
@end
@implementation GMAirPlaySceneDelegate
@end
#endif

// -------------------------------------------------------------------------------------------------------------- bridge

@interface GMAirPlayBridge : NSObject
@property(nonatomic) BOOL running;
@property(nonatomic) BOOL autoOpen;
@property(nonatomic) BOOL left; // the game left the TV: not again by itself until there is a new one
@property(nonatomic, strong) Window* window;
@property(nonatomic, strong) GMAirPlayView* view;
@property(nonatomic, copy) NSString* openId;
@property(nonatomic, copy) NSString* openName;
@property(nonatomic, strong) AVRoutePickerView* picker;
@property(nonatomic, strong) AVRouteDetector* detector;
@property(nonatomic, strong) AVPlayer* player;
@property(nonatomic, strong) AVPlayerItem* item;
@property(nonatomic) int loading; // the request that waits for the item
@property(nonatomic) double startAt;
@property(nonatomic) BOOL autoplay;
@property(nonatomic) BOOL ended;
@property(nonatomic) BOOL routed;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, copy) NSString* title;
@property(nonatomic) float volume;
@property(nonatomic) BOOL muted;
@property(nonatomic, copy) NSString* category; // the game's audio session before ours
@property(nonatomic) NSUInteger categoryOptions;
@property(nonatomic, strong) id sceneAccessory;
@end

static char KVO;
static std::atomic<bool> g_open{false};

@implementation GMAirPlayBridge

+ (GMAirPlayBridge*)shared {
    static GMAirPlayBridge* bridge = [GMAirPlayBridge new];
    return bridge;
}

- (int)start:(NSDictionary*)o {
    self.running = YES;
    self.autoOpen = [o[@"auto_open"] boolValue];
    self.left = NO;
    self.routed = NO;
    self.volume = 1;
    self.muted = NO;
    NSNotificationCenter* n = NSNotificationCenter.defaultCenter;
#if TARGET_OS_IPHONE
    [n addObserver:self selector:@selector(screensChanged) name:UIScreenDidConnectNotification object:nil];
    [n addObserver:self selector:@selector(screensChanged) name:UIScreenDidDisconnectNotification object:nil];
    [n addObserver:self selector:@selector(modeChanged) name:UIScreenModeDidChangeNotification object:nil];
    [n addObserver:self selector:@selector(screensChanged) name:UISceneWillConnectNotification object:nil];
    [n addObserver:self selector:@selector(screensChanged) name:UISceneDidDisconnectNotification object:nil];
    [n addObserver:self selector:@selector(routeChanged) name:AVAudioSessionRouteChangeNotification object:nil];
    [self watchScenes];
#else
    [n addObserver:self selector:@selector(screensChanged) name:NSApplicationDidChangeScreenParametersNotification object:nil];
#endif
    [n addObserver:self selector:@selector(itemEnded:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [self screensChanged];
    return kOk;
}

- (void)stop {
    if (!self.running) return;
    self.running = NO;
    [self discovery:NO];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self hidePicker];
    [self unload];
    [self closeScreen];
    airplay::release_frames();
#if TARGET_OS_IPHONE && __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        if (self.sceneAccessory) [game_window().rootViewController unregisterSceneAccessory:self.sceneAccessory];
    }
#endif
    self.sceneAccessory = nil;
}

// ----------------------------------------------------------------------------------------------------------- screens

#if TARGET_OS_IPHONE
// GameMaker's games have no scenes (2024.14): then UIScreen tells. An app with scenes gets the second screen as a scene, and
// from iOS 27 on only after asking for it.
- (void)watchScenes {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        UIViewController* root = game_window().rootViewController;
        if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"UIApplicationSceneManifest"] || !root || self.sceneAccessory) return;
        UISceneConfiguration* c = [UISceneConfiguration configurationWithName:nil sessionRole:UIWindowSceneSessionRoleExternalDisplayNonInteractive];
        c.delegateClass = GMAirPlaySceneDelegate.class;
        self.sceneAccessory = [root registerSceneAccessory:[UISceneAccessory externalNonInteractiveSceneAccessoryWithConfiguration:c]];
    }
#endif
}

- (NSArray<UIWindowScene*>*)externalScenes {
    NSMutableArray* list = [NSMutableArray array];
    if (@available(iOS 16.0, *)) {
        for (UIScene* s in UIApplication.sharedApplication.connectedScenes)
            if ([s.session.role isEqualToString:UIWindowSceneSessionRoleExternalDisplayNonInteractive] && [s isKindOfClass:UIWindowScene.class]) [list addObject:s];
    }
    return list;
}

- (UIWindowScene*)sceneOf:(UIScreen*)screen {
    for (UIWindowScene* s in [self externalScenes])
        if (s.screen == screen) return s;
    return nil;
}

- (NSArray<UIScreen*>*)screens {
    NSMutableArray* list = [NSMutableArray array];
    for (UIScreen* s in UIScreen.screens)
        if (s != UIScreen.mainScreen) [list addObject:s];
    for (UIWindowScene* s in [self externalScenes])
        if (s.screen && ![list containsObject:s.screen]) [list addObject:s.screen];
    return list;
}
- (NSString*)idOf:(UIScreen*)s { return [NSString stringWithFormat:@"screen:%p", (__bridge void*)s]; }
- (NSString*)nameOf:(UIScreen*)s {
    // a UIScreen has no name; while mirroring, the sound goes to the same TV, and that has one
    for (AVAudioSessionPortDescription* p in AVAudioSession.sharedInstance.currentRoute.outputs)
        if ([p.portType isEqualToString:AVAudioSessionPortAirPlay] || [p.portType isEqualToString:AVAudioSessionPortHDMI]) return p.portName;
    return @"TV";
}
- (void)modeChanged {
    if (!self.window) return;
    UIScreen* s = self.window.screen;
    self.window.frame = s.bounds;
    [self tellScreen:s];
}
- (void)tellScreen:(UIScreen*)s {
    const CGFloat scale = s.scale > 0 ? s.scale : 1;
    emit(@{@"e" : @"screen", @"on" : @YES, @"device_id" : self.openId, @"name" : [self nameOf:s], @"w" : @(round(s.bounds.size.width * scale)),
           @"h" : @(round(s.bounds.size.height * scale)), @"scale" : @(scale), @"hz" : @(s.maximumFramesPerSecond)});
}
#else
- (NSArray<NSScreen*>*)screens {
    NSScreen* here = game_window(self.window).screen ?: NSScreen.screens.firstObject;
    NSMutableArray* list = [NSMutableArray array];
    for (NSScreen* s in NSScreen.screens)
        if (s != here) [list addObject:s];
    return list;
}
- (NSString*)idOf:(NSScreen*)s { return [NSString stringWithFormat:@"screen:%@", s.deviceDescription[@"NSScreenNumber"]]; }
- (NSString*)nameOf:(NSScreen*)s {
    if (@available(macOS 10.15, *)) return s.localizedName;
    return @"Display";
}
#endif

#if TARGET_OS_IPHONE
- (void)moveTo:(UIScreen*)screen from:(NSString*)was {
    UIWindowScene* scene = [self sceneOf:screen];
    if (scene) self.window.windowScene = scene;
    else self.window.screen = screen;
    self.window.frame = screen.bounds;
    self.window.hidden = NO;
    self.openId = [self idOf:screen];
    [self tellScreen:screen];
}
#else
- (void)moveTo:(NSScreen*)screen from:(NSString*)was { // never jump to another monitor of a Mac: its name has to be the same
    if (![[self nameOf:screen] isEqualToString:self.openName]) {
        [self closeScreen];
        return;
    }
    self.openId = [self idOf:screen];
    [self.window setFrame:screen.frame display:YES];
}
#endif

- (void)screensChanged {
    if (!self.running) return;
    NSMutableArray* list = [NSMutableArray array];
    NSMutableSet* ids = [NSMutableSet set];
    for (id s in [self screens]) {
        [list addObject:@{@"device_id" : [self idOf:s], @"name" : [self nameOf:s], @"model" : @""}];
        [ids addObject:[self idOf:s]];
    }
    emit(@{@"e" : @"devices", @"devices" : list});
    if (self.window && [self.openId hasPrefix:@"screen:"] && ![ids containsObject:self.openId]) {
        // a TV that changes its mode goes away and comes back as a new screen: wait a moment, and move there
        if (list.count) {
            NSString* was = self.openId;
            NSLog(@"GMAirPlay: the second screen came back as a new one");
            [self moveTo:[self screens].firstObject from:was];
        } else {
            NSString* was = self.openId;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!self.window || ![self.openId isEqualToString:was]) return;
                for (id x in [self screens])
                    if ([[self idOf:x] isEqualToString:was]) return;
                [self closeScreen];
            });
        }
    }
    if (!list.count) self.left = NO;
    else if (self.autoOpen && !self.window && !self.left) [self openScreen:@{} rid:0];
}

- (void)openScreen:(NSDictionary*)p rid:(int)rid {
    NSString* wanted = p[@"device_id"] ?: @"";
    const BOOL windowed = [p[@"windowed"] boolValue];
#if TARGET_OS_IPHONE
    if (windowed) {
        answer(rid, kNotSupported, @"iOS has no windows: connect a TV, or use the simulated one");
        return;
    }
    UIScreen* screen = nil;
    for (UIScreen* s in [self screens])
        if (!screen && (!wanted.length || [[self idOf:s] isEqualToString:wanted])) screen = s;
    if (!screen) {
        answer(rid, kDeviceNotFound, @"there is no second screen: the player turns on screen mirroring in the Control Center");
        return;
    }
    [self closeScreen];
    UIWindowScene* scene = [self sceneOf:screen];
    if (scene) self.window = [[UIWindow alloc] initWithWindowScene:scene];
    else {
        // currentMode and overscanCompensation stay as iOS chose them: changing them can make the screen go away and come back
        self.window = [[UIWindow alloc] initWithFrame:screen.bounds];
        self.window.screen = screen;
    }
    UIViewController* c = [UIViewController new];
    self.view = [[GMAirPlayView alloc] initWithFrame:screen.bounds];
    c.view = self.view;
    self.window.rootViewController = c;
    self.window.hidden = NO;
    self.openId = [self idOf:screen];
#else
    NSScreen* screen = nil;
    for (NSScreen* s in [self screens])
        if (!windowed && !screen && (!wanted.length || [[self idOf:s] isEqualToString:wanted])) screen = s;
    if (!screen && !windowed) {
        answer(rid, kDeviceNotFound, @"there is no second screen: the player chooses the TV as a separate display in the Control Center");
        return;
    }
    [self closeScreen];
    const NSRect frame = windowed ? NSMakeRect(80, 80, 960, 540) : screen.frame;
    NSWindow* w = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:windowed ? (NSWindowStyleMaskTitled | NSWindowStyleMaskResizable) : NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.releasedWhenClosed = NO;
    w.title = @"TV";
    w.hidesOnDeactivate = NO;
    if (!windowed) {
        w.level = NSMainMenuWindowLevel + 1;
        w.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary;
        w.ignoresMouseEvents = YES;
        [w setFrame:screen.frame display:NO];
    }
    self.window = w;
    self.view = [[GMAirPlayView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    w.contentView = self.view;
    [w orderFrontRegardless]; // the game keeps the keyboard
    self.openId = windowed ? @"window" : [self idOf:screen];
    self.openName = windowed ? @"" : [self nameOf:screen];
#endif
    self.left = NO;
    if (self.player) [self.view showVideo:self.player];
    g_open = true;
#if TARGET_OS_IPHONE
    [self tellScreen:screen];
#else
    const NSSize px = [self.view convertSizeToBacking:self.view.bounds.size];
    NSInteger hz = 60;
    if (@available(macOS 12.0, *)) hz = (screen ?: w.screen ?: NSScreen.mainScreen).maximumFramesPerSecond;
    emit(@{@"e" : @"screen", @"on" : @YES, @"device_id" : self.openId, @"name" : windowed ? @"Window" : [self nameOf:screen], @"w" : @(round(px.width)),
           @"h" : @(round(px.height)), @"scale" : @(w.backingScaleFactor), @"hz" : @(hz)});
#endif
    answer(rid, kOk);
}

- (void)closeScreen {
    if (!self.window) return;
    g_open = false;
    [self.view showVideo:nil];
#if TARGET_OS_IPHONE
    self.window.hidden = YES;
    self.window.rootViewController = nil;
#else
    [self.window orderOut:nil];
    [self.window close];
#endif
    self.window = nil;
    self.view = nil;
    self.openId = nil;
    emit(@{@"e" : @"screen", @"on" : @NO});
}

- (void)show:(CMSampleBufferRef)sample fit:(int)fit {
    AVSampleBufferDisplayLayer* layer = self.view.pictures;
    if (!layer) return;
    AVLayerVideoGravity gravity = fit == 1 ? AVLayerVideoGravityResizeAspectFill : fit == 2 ? AVLayerVideoGravityResize : AVLayerVideoGravityResizeAspect;
    if (![layer.videoGravity isEqualToString:gravity]) layer.videoGravity = gravity;
    if (layer.status == AVQueuedSampleBufferRenderingStatusFailed) [layer flush]; // after the app was in the background
    if (layer.readyForMoreMediaData) [layer enqueueSampleBuffer:sample];
}

// ----------------------------------------------------------------------------------------------------- Apple's picker

- (void)showPicker:(NSDictionary*)p {
    const double x = [p[@"left"] doubleValue], y = [p[@"top"] doubleValue], w = [p[@"width"] doubleValue], h = [p[@"height"] doubleValue];
#if TARGET_OS_IPHONE
    UIView* root = game_window().rootViewController.view;
    if (!self.picker) {
        self.picker = [AVRoutePickerView new];
        self.picker.tintColor = UIColor.whiteColor;
        self.picker.prioritizesVideoDevices = YES;
    }
    const CGSize s = root.bounds.size;
    self.picker.frame = CGRectMake(x * s.width, y * s.height, w * s.width, h * s.height);
#else
    NSView* root = game_window(self.window).contentView;
    if (!self.picker) {
        self.picker = [AVRoutePickerView new];
        self.picker.routePickerButtonBordered = NO;
        [self.picker setRoutePickerButtonColor:NSColor.whiteColor forState:AVRoutePickerViewButtonStateNormal];
    }
    self.picker.player = self.player;
    const NSSize s = root.bounds.size;
    self.picker.frame = NSMakeRect(x * s.width, root.isFlipped ? y * s.height : (1 - y - h) * s.height, w * s.width, h * s.height);
#endif
    if (root && self.picker.superview != root) [root addSubview:self.picker];
}

// Apple has no call to open the list: this presses Apple's own button, inside its view
- (BOOL)press {
    const BOOL shown = self.picker != nil;
    if (!shown) [self showPicker:@{@"left" : @0, @"top" : @0, @"width" : @0.001, @"height" : @0.001}];
    NSMutableArray* views = [NSMutableArray arrayWithObject:self.picker];
    for (NSUInteger i = 0; i < views.count && i < 50; i++) {
        id v = views[i];
#if TARGET_OS_IPHONE
        if ([v isKindOfClass:UIButton.class]) {
            [static_cast<UIButton*>(v) sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
#else
        if ([v isKindOfClass:NSButton.class]) {
            dispatch_async(dispatch_get_main_queue(), ^{ [static_cast<NSButton*>(v) performClick:nil]; });
            return YES;
        }
#endif
        [views addObjectsFromArray:[v subviews]];
    }
    if (!shown) [self hidePicker];
    return NO;
}

- (void)hidePicker {
    [self.picker removeFromSuperview];
    self.picker = nil;
}

- (void)discovery:(BOOL)on {
    NSNotificationCenter* n = NSNotificationCenter.defaultCenter;
    if (on && !self.detector) {
        self.detector = [AVRouteDetector new];
        [n addObserver:self selector:@selector(routesFound) name:AVRouteDetectorMultipleRoutesDetectedDidChangeNotification object:self.detector];
        self.detector.routeDetectionEnabled = YES;
        [self routesFound];
    } else if (!on && self.detector) {
        [n removeObserver:self name:AVRouteDetectorMultipleRoutesDetectedDidChangeNotification object:self.detector];
        self.detector.routeDetectionEnabled = NO;
        self.detector = nil;
        emit(@{@"e" : @"found", @"on" : @NO});
    }
}
- (void)routesFound { emit(@{@"e" : @"found", @"on" : @(self.detector.multipleRoutesDetected)}); }

- (void)routeChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL on = self.player.externalPlaybackActive;
        NSString* name = @"AirPlay";
#if TARGET_OS_IPHONE
        for (AVAudioSessionPortDescription* p in AVAudioSession.sharedInstance.currentRoute.outputs)
            if ([p.portType isEqualToString:AVAudioSessionPortAirPlay]) {
                name = p.portName;
                if (self.player) on = YES; // music
            }
#endif
        if (!self.running || on == self.routed) return;
        self.routed = on;
        emit(@{@"e" : @"route", @"on" : @(on), @"name" : name});
    });
}

// ------------------------------------------------------------------------------------------------------------ media

- (void)load:(NSDictionary*)p rid:(int)rid {
    NSURL* url = [NSURL URLWithString:p[@"url"]];
    if (!url) {
        answer(rid, kInvalidArgument, @"this is not an address");
        return;
    }
    [self dropItem];
#if TARGET_OS_IPHONE
    AVAudioSession* session = AVAudioSession.sharedInstance; // only the category Playback goes to a TV
    if (!self.category) {
        self.category = session.category;
        self.categoryOptions = session.categoryOptions;
    }
    [session setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
#endif
    self.url = p[@"url"];
    self.title = p[@"title"];
    self.loading = rid;
    self.startAt = [p[@"position"] doubleValue];
    self.autoplay = [p[@"autoplay"] boolValue];
    self.ended = NO;
    self.item = [AVPlayerItem playerItemWithURL:url];
    [self.item addObserver:self forKeyPath:@"status" options:0 context:&KVO];
    if (!self.player) {
        self.player = [AVPlayer new];
        self.player.allowsExternalPlayback = YES;
        [self.player addObserver:self forKeyPath:@"timeControlStatus" options:0 context:&KVO];
        [self.player addObserver:self forKeyPath:@"externalPlaybackActive" options:0 context:&KVO];
        [self.view showVideo:self.player];
#if !TARGET_OS_IPHONE
        self.picker.player = self.player;
#endif
    }
    self.player.volume = self.volume;
    self.player.muted = self.muted;
    [self.player pause];
    [self.player replaceCurrentItemWithPlayerItem:self.item];
    [self tell:kLoading error:@""];
}

- (void)dropItem {
    if (self.loading) answer(self.loading, kMediaError, @"replaced by something newer");
    self.loading = 0;
    [self.item removeObserver:self forKeyPath:@"status" context:&KVO];
    self.item = nil;
}

- (void)unload {
    [self dropItem];
    if (!self.player) return;
    [self.player pause];
    [self.player replaceCurrentItemWithPlayerItem:nil];
    [self.player removeObserver:self forKeyPath:@"timeControlStatus" context:&KVO];
    [self.player removeObserver:self forKeyPath:@"externalPlaybackActive" context:&KVO];
    [self.view showVideo:nil];
#if TARGET_OS_IPHONE
    if (self.category) [AVAudioSession.sharedInstance setCategory:self.category withOptions:self.categoryOptions error:nil];
    self.category = nil;
#else
    self.picker.player = nil;
#endif
    self.player = nil;
    emit(@{@"e" : @"media", @"state" : @(kNone), @"position" : @0, @"duration" : @0, @"url" : @"", @"title" : @"", @"error" : @""});
    [self routeChanged];
}

- (void)tell:(int)state error:(NSString*)error {
    const double duration = seconds(self.item.duration);
    emit(@{@"e" : @"media", @"state" : @(state), @"position" : @(state == kLoading ? self.startAt : state == kEnded ? duration : seconds(self.player.currentTime)),
           @"duration" : @(duration), @"url" : self.url ?: @"", @"title" : self.title ?: @"", @"error" : error ?: @""});
}
- (void)tell {
    if (!self.item || self.loading || self.item.status != AVPlayerItemStatusReadyToPlay) return;
    int state = kBuffering;
    if (self.ended) state = kEnded;
    else if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) state = kPlaying;
    else if (self.player.timeControlStatus == AVPlayerTimeControlStatusPaused) state = kPaused;
    [self tell:state error:@""];
}

- (void)observeValueForKeyPath:(NSString*)key ofObject:(id)object change:(NSDictionary*)change context:(void*)context {
    if (context != &KVO) {
        [super observeValueForKeyPath:key ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.running) return;
        if ([key isEqualToString:@"externalPlaybackActive"]) [self routeChanged];
        else if ([key isEqualToString:@"timeControlStatus"]) [self tell];
        else if (object == self.item) [self itemChanged];
    });
}

- (void)itemChanged {
    AVPlayerItem* item = self.item;
    if (item.status == AVPlayerItemStatusFailed) {
        NSError* e = item.error;
        const int rid = self.loading;
        self.loading = 0;
        [self tell:kFailed error:e.localizedDescription];
        answer(rid, kMediaError, e.localizedDescription ?: @"it could not be loaded", e.code);
    } else if (item.status == AVPlayerItemStatusReadyToPlay && self.loading) {
        dispatch_block_t go = ^{
            if (self.item != item || !self.loading) return;
            const int rid = self.loading;
            self.loading = 0;
            if (self.autoplay) [self.player play];
            [self tell];
            answer(rid, kOk);
        };
        if (self.startAt > 0)
            [self.player seekToTime:CMTimeMakeWithSeconds(self.startAt, 600) completionHandler:^(BOOL) { dispatch_async(dispatch_get_main_queue(), go); }];
        else go();
    }
}

- (void)itemEnded:(NSNotification*)n {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.running || n.object != self.item) return;
        self.ended = YES;
        [self tell];
    });
}

- (void)seek:(double)to rid:(int)rid {
    self.ended = NO;
    [self.player seekToTime:CMTimeMakeWithSeconds(to, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self tell];
            answer(rid, done ? kOk : kMediaError, done ? @"" : @"replaced by something newer");
        });
    }];
}

// --------------------------------------------------------------------------------------------------------- commands

- (void)run:(int)rid name:(NSString*)name with:(NSDictionary*)p {
    // these answer by themselves, when they are done
    if ([name isEqualToString:@"screen_open"]) { [self openScreen:p rid:rid]; return; }
    if ([name isEqualToString:@"media_load"]) { [self load:p rid:rid]; return; }
    if ([name hasPrefix:@"media_"] && !self.item) { answer(rid, kNoMedia, @"nothing is loaded"); return; }
    if ([name isEqualToString:@"media_seek"]) { [self seek:[p[@"position"] doubleValue] rid:rid]; return; }

    if ([name isEqualToString:@"discovery_start"]) [self discovery:YES];
    else if ([name isEqualToString:@"discovery_stop"]) [self discovery:NO];
    else if ([name isEqualToString:@"picker"]) {
        if (![self press]) {
            answer(rid, kNotSupported, @"this system version does not let a game open the list: use airplay_button_show");
            return;
        }
    } else if ([name isEqualToString:@"button"]) [self showPicker:p];
    else if ([name isEqualToString:@"button_hide"]) [self hidePicker];
    else if ([name isEqualToString:@"screen_close"] || [name isEqualToString:@"disconnect"]) {
        self.left = YES;
        [self closeScreen];
        if ([p[@"stop"] boolValue]) [self unload];
    } else if ([name isEqualToString:@"volume"] || [name isEqualToString:@"mute"]) {
        if (p[@"level"]) self.volume = [p[@"level"] floatValue];
        else self.muted = [p[@"on"] boolValue];
        self.player.volume = self.volume;
        self.player.muted = self.muted;
        emit(@{@"e" : @"volume", @"level" : p[@"level"] ?: @(self.volume), @"muted" : @(self.muted)});
    } else if ([name isEqualToString:@"media_play"]) {
        if (self.ended) [self.player seekToTime:kCMTimeZero];
        self.ended = NO;
        [self.player play];
    } else if ([name isEqualToString:@"media_pause"]) [self.player pause];
    else if ([name isEqualToString:@"media_stop"]) [self unload];
    else {
        answer(rid, kNotSupported, [@"unknown command " stringByAppendingString:name]);
        return;
    }
    answer(rid, kOk);
}
@end

// ------------------------------------------------------------------------------------------------------- raw functions

static NSDictionary* parse(std::string_view text) {
    NSData* data = [NSData dataWithBytes:text.data() length:text.size()];
    id o = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [o isKindOfClass:NSDictionary.class] ? o : nil;
}

std::string __airplay_get_platform() {
    const NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    return std::string(TARGET_OS_IPHONE ? "iOS " : "macOS ") + std::to_string(v.majorVersion) + "." + std::to_string(v.minorVersion);
}

bool __airplay_is_supported() { return true; }

std::int32_t __airplay_start(std::string_view options, const GMFunction& on_event) {
    NSDictionary* o = parse(options);
    if (!o) return kInvalidArgument;
    {
        std::lock_guard<std::mutex> lock(g_mx);
        g_event = on_event;
    }
    __block int code = kOk;
    on_main(^{ code = [GMAirPlayBridge.shared start:o]; });
    return code;
}

std::int32_t __airplay_command(double request, std::string_view name, std::string_view data) {
    NSString* n = [[NSString alloc] initWithBytes:name.data() length:name.size() encoding:NSUTF8StringEncoding];
    NSDictionary* p = parse(data);
    if (!p || !n) return kInvalidArgument;
    if ([n isEqualToString:@"test_pixel"]) return airplay::last_pixel([p[@"x"] intValue], [p[@"y"] intValue]); // for the autotest
    if (!GMAirPlayBridge.shared.running) return kInvalidArgument;
    const int rid = static_cast<int>(request);
    on_main(^{ [GMAirPlayBridge.shared run:rid name:n with:p]; });
    return kOk;
}

std::int32_t __airplay_stop() {
    {
        std::lock_guard<std::mutex> lock(g_mx);
        g_event = GMFunction();
    }
    on_main(^{ [GMAirPlayBridge.shared stop]; });
    return kOk;
}

std::int32_t __airplay_submit(std::int32_t width, std::int32_t height, std::int32_t fit) {
    if (!g_open) return kDeviceNotFound;
    const char* error = nullptr;
    CMSampleBufferRef sample = airplay::copy_target(width, height, &error);
    if (!sample) {
        static int told = 0;
        if (told++ < 5) NSLog(@"GMAirPlay: %s", error ? error : "?");
        return kSdkError;
    }
    if (NSThread.isMainThread) [GMAirPlayBridge.shared show:sample fit:fit];
    else {
        id keep = (__bridge id)sample;
        dispatch_async(dispatch_get_main_queue(), ^{ [GMAirPlayBridge.shared show:(__bridge CMSampleBufferRef)keep fit:fit]; });
    }
    CFRelease(sample);
    return kOk;
}
