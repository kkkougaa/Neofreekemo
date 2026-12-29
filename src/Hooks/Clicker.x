//
//  Clicker.x
//  NeoFreeBird
//

#import <UIKit/UIGestureRecognizerSubclass.h>
#import "HookHelpers.h"
#import "Core/NFBClickerStore.h"
#import "Core/NFBClickerRemind.h"

// MARK: - Clicker
//
// A BUG Clicker character sitting on the home timeline. The character page is the desktop
// app's own pet.html with its scripts (BHTwitter.bundle/Clicker), shown in a transparent
// WKWebView; ios-bridge.js stands in for the Electron preload and talks to this file the way
// the desktop main process would. Only the parts of the character window that make sense in X
// are answered: data, the hit mask, dragging and line sounds. Menus, capture, reminders and the
// desktop music and typing listeners are left out.
//
// The character rides on X's quick composer bar ("What's happening?" above the tab bar). The
// host view lives in the bar's window, just above the window subview that holds the bar, so
// modals still cover it. A display link copies the bar's on-screen frame and visibility every
// frame: when the bar slides, fades or shrinks away on scroll the character goes with it.
// In free mode the character stands at a fixed spot instead, still only while the bar is up.
//
// While a post is being written the character moves onto the composer's toolbar (the row with
// the photo, camera and GIF buttons, TCRComposerToolbarView) the same way, and nods along with
// typing there, as the desktop app does with the keyboard.
//
// Characters brought in from a .cvclk (NFBClickerStore) are opened in the page by the desktop
// importer itself (ios-import.js); this side only hands over the original, still locked file.

static NSString* const kClickerOn = @"kemo_clicker";
static NSString* const kClickerFree = @"kemo_clicker_free";
static NSString* const kClickerSize = @"kemo_clicker_size";
static NSString* const kClickerBarX = @"kemo_clicker_bar_x";
static NSString* const kClickerBarY = @"kemo_clicker_bar_y";
static NSString* const kClickerFreeX = @"kemo_clicker_free_x";
static NSString* const kClickerFreeY = @"kemo_clicker_free_y";
static NSString* const kClickerFlip = @"kemo_clicker_flip";
static NSString* const kClickerLock = @"kemo_clicker_lock";
static NSString* const kClickerSound = @"kemo_clicker_sound";
static NSString* const kClickerCompose = @"kemo_clicker_compose";
static NSString* const kClickerComposeX = @"kemo_clicker_compose_x";
static NSString* const kClickerComposeY = @"kemo_clicker_compose_y";
static NSString* const kClickerTyping = @"kemo_clicker_typing";
// Set by the settings page's "adjust on the timeline" row, cleared by the panel's Done.
static NSString* const kClickerAdjust = @"kemo_clicker_adjust";

typedef struct {
    BOOL on, free, flip, lock, sound, compose, typing, adjust, dock, allTabs;
    NSInteger size, barX, barY, freeX, freeY, composeX, composeY, charIndex, dockY;
    NSInteger bubbleX, bubbleY, bubbleSize, idle;
} ClickerPrefs;

static ClickerPrefs gPrefs;
// The chosen .cvclk (NFBClickerStore), "" for the built-in character. Kept out of the struct.
static NSString* gCharEntry = @"";
// Whether the character is on the composer toolbar right now (else on the home bar).
static BOOL gOnCompose;

static ClickerPrefs ReadClickerPrefs(void) {
    ClickerPrefs p;
    p.on = [BHTSettings boolForKey:kClickerOn];
    p.free = [BHTSettings boolForKey:kClickerFree];
    p.flip = [BHTSettings boolForKey:kClickerFlip];
    p.lock = [BHTSettings boolForKey:kClickerLock];
    p.sound = [BHTSettings boolForKey:kClickerSound];
    p.size = MAX(48, MIN(320, [BHTSettings integerForKey:kClickerSize]));
    p.barX = [BHTSettings integerForKey:kClickerBarX];
    p.barY = [BHTSettings integerForKey:kClickerBarY];
    p.freeX = [BHTSettings integerForKey:kClickerFreeX];
    p.freeY = [BHTSettings integerForKey:kClickerFreeY];
    p.compose = [BHTSettings boolForKey:kClickerCompose];
    p.typing = [BHTSettings boolForKey:kClickerTyping];
    p.composeX = [BHTSettings integerForKey:kClickerComposeX];
    p.composeY = [BHTSettings integerForKey:kClickerComposeY];
    p.charIndex = [NFBClickerStore selectedIndex];
    p.adjust = [[NSUserDefaults standardUserDefaults] boolForKey:kClickerAdjust];
    p.dock = [BHTSettings boolForKey:@"kemo_clicker_dock"];
    p.dockY = [BHTSettings integerForKey:@"kemo_clicker_dock_y"];
    p.allTabs = [BHTSettings boolForKey:@"kemo_clicker_all_tabs"];
    p.bubbleX = [BHTSettings integerForKey:@"kemo_clicker_bubble_x"];
    p.bubbleY = [BHTSettings integerForKey:@"kemo_clicker_bubble_y"];
    p.bubbleSize = MAX(50, MIN(200, [BHTSettings integerForKey:@"kemo_clicker_bubble_size"]));
    p.idle = MAX(0, [BHTSettings integerForKey:@"kemo_clicker_idle"]);
    return p;
}

// MARK: - Geometry

// The desktop window is the character square with room around it for the speech bubble
// (above), ears and tails (sides) and the drag shadow (below). Same shape, phone-sized pads.
typedef struct {
    CGFloat size, side, zone, bottom, width, height;
} ClickerGeom;

static ClickerGeom ClickerGeometry(NSInteger size) {
    ClickerGeom g;
    g.size = size;
    g.side = MAX(100, round(size * 0.9));
    g.zone = MAX(140, round(size * 0.8));
    g.bottom = MAX(40, round(size * 0.3));
    g.width = g.size + g.side * 2;
    g.height = g.size + g.zone + g.bottom;
    return g;
}

// MARK: - Files

static NSURL* ClickerDir(void) {
    static NSURL* dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dir = [[BHTBundle sharedBundle] pathForFile:@"Clicker"];
    });
    return dir;
}

static NSString* SniffMime(NSData* d, NSString* ext) {
    const uint8_t* b = d.bytes;
    NSUInteger n = d.length;
    if (n >= 8 && b[0] == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') {
        return @"image/png";
    }
    if (n >= 3 && b[0] == 0xFF && b[1] == 0xD8) {
        return @"image/jpeg";
    }
    if (n >= 12 && memcmp(b, "RIFF", 4) == 0 && memcmp(b + 8, "WEBP", 4) == 0) {
        return @"image/webp";
    }
    if (n >= 6 && memcmp(b, "GIF8", 4) == 0) {
        return @"image/gif";
    }
    NSDictionary* byExt = @{
        @"png": @"image/png", @"jpg": @"image/jpeg", @"jpeg": @"image/jpeg", @"webp": @"image/webp",
        @"gif": @"image/gif", @"wav": @"audio/wav", @"mp3": @"audio/mpeg", @"ogg": @"audio/ogg",
        @"m4a": @"audio/mp4", @"ttf": @"font/ttf", @"otf": @"font/otf", @"woff": @"font/woff",
        @"woff2": @"font/woff2"
    };
    return byExt[ext.lowercaseString];
}

// A file next to character.json as a data: URL, as the desktop characters.js does. Names
// with a path in them are refused; web and data URLs pass through.
static NSString* ClickerFileURL(NSURL* charDir, id name, NSUInteger maxBytes) {
    if (![name isKindOfClass:[NSString class]] || [name length] == 0) {
        return @"";
    }
    NSString* s = name;
    if ([s hasPrefix:@"data:"] || [s hasPrefix:@"https:"] || [s hasPrefix:@"http:"]) {
        return s;
    }
    if ([s containsString:@"/"] || [s containsString:@"\\"] || [s hasPrefix:@"."]) {
        return @"";
    }
    // .bcp is the desktop app's lock for one PC; it never opens here.
    if ([s.pathExtension.lowercaseString isEqualToString:@"bcp"]) {
        return @"";
    }
    NSData* d = [NSData dataWithContentsOfURL:[charDir URLByAppendingPathComponent:s]];
    if (d.length == 0 || d.length > maxBytes) {
        return @"";
    }
    NSString* mime = SniffMime(d, s.pathExtension);
    if (!mime) {
        return @"";
    }
    return [NSString stringWithFormat:@"data:%@;base64,%@", mime, [d base64EncodedStringWithOptions:0]];
}

static NSArray<NSString*>* ClickerSlots(void) {
    static NSArray* slots;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray* a = [@[
            @"back1", @"back2", @"head1", @"head2", @"head3", @"head4", @"head5", @"body", @"body2", @"side1",
            @"side2"
        ] mutableCopy];
        for (int i = 1; i <= 4; i++) {
            [a addObject:[NSString stringWithFormat:@"ex%d", i]];
            [a addObject:[NSString stringWithFormat:@"ex%dp", i]];
        }
        for (NSString* top in @[@"partTop", @"partTop2", @"partTop3"]) {
            [a addObjectsFromArray:@[top, [top stringByAppendingString:@"Blink"], [top stringByAppendingString:@"Sh"]]];
        }
        [a addObjectsFromArray:@[@"bbTL", @"bbTR", @"bbBL", @"bbBR", @"bbSkin", @"petImg1", @"petImg2", @"petImg3"]];
        slots = [a copy];
    });
    return slots;
}

static NSURL* ClickerCharDir(NSString* charId) {
    return [ClickerDir() URLByAppendingPathComponent:[@"assets/characters" stringByAppendingPathComponent:charId]];
}

// characters.js resolve(): the character plus a <slot>Url for every picture.
static NSDictionary* ClickerCharacter(NSString* charId) {
    NSURL* dir = ClickerCharDir(charId);
    NSData* json = [NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"character.json"]];
    NSDictionary* c = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
    if (![c isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSUInteger maxImage = 8 * 1024 * 1024;
    NSMutableDictionary* out = [c mutableCopy];
    out[@"id"] = charId;
    for (NSString* slot in ClickerSlots()) {
        out[[slot stringByAppendingString:@"Url"]] = ClickerFileURL(dir, c[slot], maxImage);
    }
    out[@"soundUrl"] = ClickerFileURL(dir, c[@"soundFile"], 2 * 1024 * 1024);
    out[@"fontUrl"] = ClickerFileURL(dir, c[@"fontFile"], 12 * 1024 * 1024);
    NSMutableArray* rig = [NSMutableArray array];
    BOOL ear = NO;
    if ([c[@"rig"] isKindOfClass:[NSArray class]]) {
        for (id part in c[@"rig"]) {
            if (![part isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSMutableDictionary* p = [part mutableCopy];
            p[@"url"] = ClickerFileURL(dir, part[@"img"], maxImage);
            [rig addObject:p];
            ear = ear || [part[@"kind"] isEqual:@"ear"];
        }
    }
    out[@"rig"] = rig;
    out[@"head1EdgeUrl"] = ear ? out[@"head1Url"] : @"";
    return out;
}

static NSString* ClickerJSON(id obj) {
    if (!obj || obj == [NSNull null]) {
        return @"null";
    }
    NSData* d = [NSJSONSerialization dataWithJSONObject:@[obj] options:0 error:nil];
    NSString* s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    // Wrapped in an array so plain strings and numbers serialize too; strip the brackets.
    return s.length >= 2 ? [s substringWithRange:NSMakeRange(1, s.length - 2)] : @"null";
}

// MARK: - Touch tracker

// Watches the finger in window coordinates without taking part: it never recognizes, so the
// page still gets every touch. The desktop main process reads the cursor the same way while
// pet.js drags.
@interface NFBClickerTouchTracker : UIGestureRecognizer
@property (nonatomic) CGPoint last;
@property (nonatomic) BOOL down;
@end

@implementation NFBClickerTouchTracker
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesBegan:touches withEvent:event];
    self.down = YES;
    self.last = [touches.anyObject locationInView:nil];
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesMoved:touches withEvent:event];
    self.last = [touches.anyObject locationInView:nil];
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesEnded:touches withEvent:event];
    self.last = [touches.anyObject locationInView:nil];
    self.down = NO;
    self.state = UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesCancelled:touches withEvent:event];
    self.down = NO;
    self.state = UIGestureRecognizerStateFailed;
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer*)other {
    return NO;
}
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer*)other {
    return NO;
}
@end

// WKUserContentController keeps its handler; this keeps the host view from leaking.
@interface NFBClickerScriptProxy : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) id<WKScriptMessageHandler> target;
@end

@implementation NFBClickerScriptProxy
- (void)userContentController:(WKUserContentController*)controller didReceiveScriptMessage:(WKScriptMessage*)message {
    [self.target userContentController:controller didReceiveScriptMessage:message];
}
@end

// MARK: - Host view

@interface NFBClickerView : UIView <WKScriptMessageHandler, WKNavigationDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) WKWebView* web;
@property (nonatomic, strong) NFBClickerTouchTracker* tracker;
@property (nonatomic, strong) NSData* maskBits;
@property (nonatomic) NSInteger maskW, maskH;
@property (nonatomic, strong) NSMutableDictionary<NSString*, NSValue*>* hots;
@property (nonatomic) BOOL dragging;
@property (nonatomic) CGPoint dragTouch;
@property (nonatomic) CGPoint dragFrom;
@property (nonatomic) CGRect sentArea;
@property (nonatomic) BOOL ready;
// .cvclk files the page has already opened (it keeps them), so they are not sent again.
@property (nonatomic, strong) NSMutableSet<NSString*>* sentFiles;
- (void)pushData;
- (void)typed;
- (void)js:(NSString*)script;
- (void)emit:(NSString*)channel value:(id)value;
- (void)sendArea;
@end

static void ClickerTick(void);
static void ClickerAdjustPanelUpdate(UIWindow* window, BOOL compose);
static void ClickerAdjustPanelRemove(void);
static void ClickerAdjustPanelRefresh(void);

// The page's last words for the shake dump (errors, bubbles, masks), and the placement state.
static NSMutableArray<NSString*>* gClickerLog;
static NSString* gClickerState = @"";

static void ClickerLog(NSString* line) {
    if (!gClickerLog) {
        gClickerLog = [NSMutableArray array];
    }
    static NSDateFormatter* time;
    if (!time) {
        time = [NSDateFormatter new];
        time.dateFormat = @"HH:mm:ss.SSS";
    }
    [gClickerLog addObject:[NSString stringWithFormat:@"%@ %@", [time stringFromDate:[NSDate date]], line]];
    if (gClickerLog.count > 40) {
        [gClickerLog removeObjectAtIndex:0];
    }
}

@implementation NFBClickerView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.hots = [NSMutableDictionary dictionary];
        self.sentFiles = [NSMutableSet set];
        self.sentArea = CGRectNull;

        WKWebViewConfiguration* config = [WKWebViewConfiguration new];
        config.allowsInlineMediaPlayback = YES;
        config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
        WKUserContentController* content = [WKUserContentController new];
        NSString* lang = [NSLocale preferredLanguages].firstObject ?: @"ko";
        NSString* code = [lang hasPrefix:@"ko"]   ? @"ko"
                         : [lang hasPrefix:@"ja"] ? @"ja"
                         : [lang hasPrefix:@"zh-Hans"] ? @"zhcn"
                         : [lang hasPrefix:@"zh"] ? @"zh"
                                                  : @"en";
        NSString* bridge =
            [NSString stringWithContentsOfURL:[ClickerDir() URLByAppendingPathComponent:@"ios-bridge.js"]
                                     encoding:NSUTF8StringEncoding
                                        error:nil] ?: @"";
        NSString* source = [NSString stringWithFormat:@"window.__clkLang=%@;\n%@", ClickerJSON(code), bridge];
        [content addUserScript:[[WKUserScript alloc] initWithSource:source
                                                      injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                   forMainFrameOnly:YES]];
        // The desktop importer, bundled (tools/clicker): opens .cvclk files in the page.
        NSString* importer =
            [NSString stringWithContentsOfURL:[ClickerDir() URLByAppendingPathComponent:@"ios-import.js"]
                                     encoding:NSUTF8StringEncoding
                                        error:nil];
        if (importer.length) {
            [content addUserScript:[[WKUserScript alloc] initWithSource:importer
                                                          injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                       forMainFrameOnly:YES]];
        }
        NFBClickerScriptProxy* proxy = [NFBClickerScriptProxy new];
        proxy.target = self;
        [content addScriptMessageHandler:proxy name:@"clicker"];
        config.userContentController = content;

        WKWebView* web = [[WKWebView alloc] initWithFrame:self.bounds configuration:config];
        web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        web.opaque = NO;
        web.backgroundColor = UIColor.clearColor;
        web.scrollView.backgroundColor = UIColor.clearColor;
        web.scrollView.scrollEnabled = NO;
        web.scrollView.bounces = NO;
        // Never zoom: the page must stay 1 CSS px = 1 pt, like the hit mask (see ios-bridge.js).
        web.scrollView.minimumZoomScale = 1;
        web.scrollView.maximumZoomScale = 1;
        web.scrollView.pinchGestureRecognizer.enabled = NO;
        web.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        if (@available(iOS 16.4, *)) {
            web.inspectable = YES;
        }
        web.navigationDelegate = self;
        [self addSubview:web];
        self.web = web;

        NFBClickerTouchTracker* tracker = [[NFBClickerTouchTracker alloc] initWithTarget:nil action:nil];
        tracker.cancelsTouchesInView = NO;
        tracker.delaysTouchesBegan = NO;
        tracker.delaysTouchesEnded = NO;
        tracker.delegate = self;
        [self addGestureRecognizer:tracker];
        self.tracker = tracker;

        NSURL* dir = ClickerDir();
        NSURLComponents* page = [NSURLComponents
            componentsWithURL:[dir URLByAppendingPathComponent:@"src/pet/pet.html"]
            resolvingAgainstBaseURL:NO];
        page.query = @"id=home";
        if (dir && page.URL) {
            [web loadFileURL:page.URL allowingReadAccessToURL:dir];
        }
    }
    return self;
}

// iOS can kill the page's process in the background; start it again from scratch.
- (void)webViewWebContentProcessDidTerminate:(WKWebView*)webView {
    self.ready = NO;
    self.maskBits = nil;
    [self.hots removeAllObjects];
    [self.sentFiles removeAllObjects];
    self.sentArea = CGRectNull;
    [webView reload];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other {
    return YES;
}

// Only the drawn character (and pet.js's extra hot spots) take touches; everything else
// falls through to X underneath, like the desktop window's click-through.
- (BOOL)wantsPoint:(CGPoint)p {
    CGSize s = self.bounds.size;
    if (s.width <= 0 || s.height <= 0 || !CGRectContainsPoint(self.bounds, p)) {
        return NO;
    }
    for (NSValue* v in self.hots.allValues) {
        if (CGRectContainsPoint(v.CGRectValue, p)) {
            return YES;
        }
    }
    NSData* bits = self.maskBits;
    if (!bits || self.maskW <= 0 || self.maskH <= 0) {
        return NO;
    }
    NSInteger gx = MIN(self.maskW - 1, (NSInteger)floor(p.x / s.width * self.maskW));
    NSInteger gy = MIN(self.maskH - 1, (NSInteger)floor(p.y / s.height * self.maskH));
    NSUInteger i = (NSUInteger)(gy * self.maskW + gx);
    return i < bits.length && ((const uint8_t*)bits.bytes)[i] == 1;
}

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    if (self.hidden || self.alpha < 0.05 || !self.ready) {
        return nil;
    }
    if (self.dragging && !self.tracker.down) {
        self.dragging = NO; // the page never said the drag ended
    }
    if (!self.dragging && ![self wantsPoint:point]) {
        return nil;
    }
    // 7.3.228: the user: "가끔 메인화면에서 트윗버튼 플러스 안 눌림". The character
    // docks above the composer bar and can stand over X's tweet button (the
    // 7.3.226 dump: host x 169..199 + character, button x 372..420); X's
    // buttons and tabs underneath win over the drawn character.
    if (!self.dragging && [self pointIsOverXButton:point]) {
        return nil;
    }
    return [super hitTest:point withEvent:event];
}

- (BOOL)pointIsOverXButton:(CGPoint)point {
    UIView* parent = self.superview;
    if (!parent) {
        return NO;
    }
    NSArray<UIView*>* siblings = parent.subviews;
    NSUInteger mine = [siblings indexOfObjectIdenticalTo:self];
    if (mine == NSNotFound) {
        return NO;
    }
    CGPoint inParent = [self convertPoint:point toView:parent];
    for (NSInteger i = (NSInteger)mine - 1; i >= 0; i--) {
        UIView* below = siblings[(NSUInteger)i];
        if (below.hidden || below.alpha < 0.01 || !below.userInteractionEnabled) {
            continue;
        }
        UIView* hit = [below hitTest:[parent convertPoint:inParent toView:below] withEvent:nil];
        if (!hit) {
            continue;
        }
        for (UIView* cursor = hit; cursor; cursor = cursor.superview) {
            NSString* name = NSStringFromClass([cursor class]);
            if ([name hasPrefix:@"XDSButton"] || [name hasSuffix:@"TabBarItemView"] || [name containsString:@"FloatingActionButton"]) {
                return YES;
            }
            if (cursor == below) {
                break;
            }
        }
        return NO;
    }
    return NO;
}

- (void)js:(NSString*)script {
    [self.web evaluateJavaScript:script completionHandler:nil];
}

- (void)resolve:(NSInteger)cb value:(id)value {
    if (cb <= 0) {
        return;
    }
    [self js:[NSString stringWithFormat:@"window.__clk&&__clk.resolve(%ld,%@)", (long)cb, ClickerJSON(value)]];
}

- (void)emit:(NSString*)channel value:(id)value {
    [self js:[NSString stringWithFormat:@"window.__clk&&__clk.emit(%@,%@)", ClickerJSON(channel), ClickerJSON(value)]];
}

- (NSDictionary*)areaDict {
    CGRect a = self.sentArea;
    if (CGRectIsNull(a)) {
        a = self.bounds;
    }
    return @{
        @"left": @(round(CGRectGetMinX(a))),
        @"top": @(round(CGRectGetMinY(a))),
        @"right": @(round(CGRectGetMaxX(a))),
        @"bottom": @(round(CGRectGetMaxY(a)))
    };
}

// main.js petPayload(): what one character window needs. A character from a .cvclk goes
// as the file itself (charFile, base64) the first time; the page opens it with the desktop
// importer and keeps it, and later payloads only name it (charKey).
- (NSDictionary*)payload {
    static NSDictionary* builtIn;
    if (!builtIn) {
        builtIn = ClickerCharacter(@"default");
    }
    if (!builtIn) {
        return nil;
    }
    ClickerGeom g = ClickerGeometry(gPrefs.size);
    NSMutableDictionary* p = [@{
        @"pet": @{
            @"id": @"home",
            @"charId": @"default",
            @"size": @(gPrefs.size),
            @"flip": @(gPrefs.flip),
            @"lock": @(gPrefs.lock),
            @"mute": @(!gPrefs.sound),
            @"music": @([BHTSettings boolForKey:@"kemo_clicker_music_beat"] ||
                        [BHTSettings boolForKey:@"kemo_clicker_video_beat"]),
            @"typing": @((BOOL)(gOnCompose && gPrefs.typing)),
            @"keyBg": @"",
            @"alwaysOnTop": @YES,
            @"clickThrough": @YES
        },
        @"geom": @{
            @"size": @(g.size),
            @"side": @(g.side),
            @"bubbleZone": @(g.zone),
            @"bottom": @(g.bottom),
            @"width": @(g.width),
            @"height": @(g.height)
        },
        @"lift": @0,
        @"area": [self areaDict],
        @"prefs": @{
            @"react": @{@"sense": @5, @"keyEvery": @1, @"beatOffset": @0, @"sound": @"music"},
            @"ui": @{
                @"bubbleTheme": @"dark",
                @"bubbleFont": @14,
                @"lite": @NO,
                @"menuStyle": @"native",
                @"reduceMotion": @(UIAccessibilityIsReduceMotionEnabled()),
                @"restIdle": @NO,
                @"motionOs": @YES
            },
            @"update": @{@"auto": @NO}
        }
    } mutableCopy];
    // Speech bubble offset and size, and the idle-talk interval, are this app's settings laid
    // over the character; the bridge applies them (ios-bridge.js fill()).
    p[@"clk"] = @{
        @"bubbleX": @(gPrefs.bubbleX),
        @"bubbleY": @(gPrefs.bubbleY),
        @"bubbleSize": @(gPrefs.bubbleSize),
        @"idleMs": @(gPrefs.idle * 1000)
    };
    NSString* entry = gCharEntry;
    if (entry.length) {
        p[@"charKey"] = entry;
        p[@"charIndex"] = @(gPrefs.charIndex);
        p[@"charDefault"] = builtIn;
        if (![self.sentFiles containsObject:entry]) {
            NSData* file = [NFBClickerStore fileForEntry:entry];
            if (file.length) {
                p[@"charFile"] = [file base64EncodedStringWithOptions:0];
            }
        }
    } else {
        p[@"char"] = builtIn;
    }
    return p;
}

- (void)pushData {
    if (self.ready) {
        [self emit:@"data" value:[self payload]];
    }
}

// The part of the page that is on screen, so pet.js keeps the speech bubble inside it.
- (void)sendArea {
    UIWindow* w = self.window;
    if (!w) {
        return;
    }
    CGRect screen = UIEdgeInsetsInsetRect(w.bounds, UIEdgeInsetsMake(w.safeAreaInsets.top, 4, 0, 4));
    CGRect visible = CGRectIntersection([self convertRect:screen fromView:w], self.bounds);
    if (CGRectIsNull(visible)) {
        visible = CGRectZero;
    }
    CGRect old = self.sentArea;
    if (!CGRectIsNull(old) && fabs(old.origin.x - visible.origin.x) < 1 && fabs(old.origin.y - visible.origin.y) < 1 &&
        fabs(old.size.width - visible.size.width) < 1 && fabs(old.size.height - visible.size.height) < 1) {
        return;
    }
    self.sentArea = visible;
    if (self.ready) {
        [self emit:@"area" value:[self areaDict]];
    }
}

- (void)userContentController:(WKUserContentController*)controller didReceiveScriptMessage:(WKScriptMessage*)message {
    NSDictionary* m = message.body;
    if (![m isKindOfClass:[NSDictionary class]]) {
        return;
    }
    NSString* op = m[@"op"];
    NSArray* args = [m[@"args"] isKindOfClass:[NSArray class]] ? m[@"args"] : @[];
    NSInteger cb = [m[@"cb"] integerValue];

    if ([op isEqualToString:@"ready"]) {
        self.ready = YES;
        [self resolve:cb value:[self payload]];
    } else if ([op isEqualToString:@"mask"]) {
        NSDictionary* mask = args.firstObject;
        if (![mask isKindOfClass:[NSDictionary class]] || ![mask[@"bits"] isKindOfClass:[NSArray class]]) {
            return;
        }
        NSArray* list = mask[@"bits"];
        NSMutableData* bits = [NSMutableData dataWithLength:list.count];
        uint8_t* b = bits.mutableBytes;
        for (NSUInteger i = 0; i < list.count; i++) {
            b[i] = [list[i] integerValue] == 1 ? 1 : 0;
        }
        self.maskW = [mask[@"gw"] integerValue];
        self.maskH = [mask[@"gh"] integerValue];
        self.maskBits = bits;
    } else if ([op isEqualToString:@"hot"]) {
        NSDictionary* r = args.count > 0 ? args[0] : nil;
        NSString* key = args.count > 1 && [args[1] isKindOfClass:[NSString class]] ? args[1] : @"remind";
        if ([r isKindOfClass:[NSDictionary class]] && r[@"l"]) {
            CGFloat l = [r[@"l"] doubleValue], t = [r[@"t"] doubleValue];
            self.hots[key] =
                [NSValue valueWithCGRect:CGRectMake(l, t, [r[@"r"] doubleValue] - l, [r[@"b"] doubleValue] - t)];
        } else {
            [self.hots removeObjectForKey:key];
        }
    } else if ([op isEqualToString:@"dragStart"]) {
        if (gPrefs.lock || !self.tracker.down) {
            [self resolve:cb value:@NO];
            return;
        }
        self.dragging = YES;
        self.dragTouch = self.tracker.last;
        self.dragFrom = gOnCompose     ? CGPointMake(gPrefs.composeX, gPrefs.composeY)
                        : gPrefs.free ? CGPointMake(gPrefs.freeX, gPrefs.freeY)
                                      : CGPointMake(gPrefs.barX, gPrefs.barY);
        [self resolve:cb value:@YES];
    } else if ([op isEqualToString:@"dragMove"]) {
        if (!self.dragging) {
            return;
        }
        CGPoint now = self.tracker.last;
        CGFloat dx = now.x - self.dragTouch.x, dy = now.y - self.dragTouch.y;
        if (gOnCompose) {
            gPrefs.composeX = MAX(-200, MIN(200, lround(self.dragFrom.x + dx)));
        } else if (gPrefs.free) {
            // Free spot: x from the left edge, y from the bottom edge.
            gPrefs.freeX = MAX(0, MIN(500, lround(self.dragFrom.x + dx)));
            gPrefs.freeY = MAX(0, MIN(1000, lround(self.dragFrom.y - dy)));
        } else {
            // On the bar it only slides sideways.
            gPrefs.barX = MAX(-200, MIN(200, lround(self.dragFrom.x + dx)));
        }
        ClickerTick();
    } else if ([op isEqualToString:@"dragEnd"]) {
        if (!self.dragging) {
            return;
        }
        self.dragging = NO;
        NSUserDefaults* d = [NSUserDefaults standardUserDefaults];
        if (gOnCompose) {
            [d setInteger:gPrefs.composeX forKey:kClickerComposeX];
        } else if (gPrefs.free) {
            [d setInteger:gPrefs.freeX forKey:kClickerFreeX];
            [d setInteger:gPrefs.freeY forKey:kClickerFreeY];
        } else {
            [d setInteger:gPrefs.barX forKey:kClickerBarX];
        }
    } else if ([op isEqualToString:@"log"]) {
        if (args.count > 0 && [args[0] isKindOfClass:[NSString class]]) {
            ClickerLog(args[0]);
        }
    } else if ([op isEqualToString:@"charInfo"]) {
        NSString* key = args.count > 0 && [args[0] isKindOfClass:[NSString class]] ? args[0] : nil;
        if (!key) {
            return;
        }
        NSArray* names = args.count > 1 && [args[1] isKindOfClass:[NSArray class]] ? args[1] : @[];
        BOOL locked = args.count > 2 && [args[2] respondsToSelector:@selector(boolValue)] && [args[2] boolValue];
        NSString* error = args.count > 3 && [args[3] isKindOfClass:[NSString class]] ? args[3] : @"";
        // Opened or not, the page has the file; a broken one is not sent again either.
        [self.sentFiles addObject:key];
        [NFBClickerStore noteEntry:key names:names locked:locked error:error];
    } else if ([op isEqualToString:@"charNeed"]) {
        NSString* key = args.count > 0 && [args[0] isKindOfClass:[NSString class]] ? args[0] : nil;
        NSDictionary* entry = nil;
        for (NSDictionary* e in [NFBClickerStore entries]) {
            if ([e[@"id"] isEqual:key]) {
                entry = e;
            }
        }
        // The page lost it (it reloaded); send it again unless it failed to open.
        if (key && [entry[@"error"] length] == 0 && [self.sentFiles containsObject:key]) {
            [self.sentFiles removeObject:key];
            [self pushData];
        }
    } else if ([op isEqualToString:@"lineSound"]) {
        NSString* charId = args.count > 0 && [args[0] isKindOfClass:[NSString class]] ? args[0] : @"default";
        if ([charId containsString:@"/"] || [charId hasPrefix:@"."]) {
            [self resolve:cb value:@""];
            return;
        }
        [self resolve:cb value:ClickerFileURL(ClickerCharDir(charId), args.count > 1 ? args[1] : nil, 2 * 1024 * 1024)];
    } else if (cb > 0) {
        [self resolve:cb value:nil];
    }
}

// main.js reactTo('typing', {kind: 'key'}): one nod per keystroke.
- (void)typed {
    if (self.ready && !self.hidden) {
        [self js:@"window.__clk&&__clk.emit('react',{kind:'key'})"];
    }
}

@end

// MARK: - Placement

static NSHashTable<UIView*>* gHomeBars;
static NSHashTable<UIView*>* gComposeBars;
static NFBClickerView* gHost;
static CADisplayLink* gLink;
static __weak UIView* gLastAnchor;
static NSInteger gHostSize;
static BOOL gHostOnCompose;

@interface NFBClickerTicker : NSObject
@end

@implementation NFBClickerTicker
- (void)tick:(CADisplayLink*)link {
    ClickerTick();
}
@end

// 7.3.159, for the shake dump: the last changes of where the character stands
// and whether it shows (the state line only has the latest tick).
static NSMutableArray<NSString*>* gClickerTrail;

static void ClickerTrail(NSString* line) {
    static NSDateFormatter* formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    }
    if (!gClickerTrail) gClickerTrail = [NSMutableArray array];
    [gClickerTrail addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], line]];
    while (gClickerTrail.count > 24) [gClickerTrail removeObjectAtIndex:0];
}

static void ClickerHide(void) {
    ClickerAdjustPanelRemove();
    if (gHost && !gHost.hidden) {
        ClickerTrail(@"hidden: nothing to follow (no anchor, or its top view is not the window's)");
        gHost.hidden = YES;
        gHost.dragging = NO;
    }
}

static void ClickerStopLink(void) {
    [gLink invalidate];
    gLink = nil;
}

static void ClickerStartLink(void) {
    if (gLink) {
        return;
    }
    gLink = [CADisplayLink displayLinkWithTarget:[NFBClickerTicker new] selector:@selector(tick:)];
    [gLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

// A bar that is in a window; a hidden one still counts, its visibility just reads 0.
static UIView* ClickerBarIn(NSHashTable<UIView*>* bars) {
    UIView* best = nil;
    for (UIView* v in bars.allObjects) {
        if (v.window && (!best || (best.hidden && !v.hidden))) {
            best = v;
        }
    }
    return best;
}

// The composer's toolbar wins while a post is being written; the home bar is still in its
// window underneath then, covered.
static UIView* ClickerCurrentAnchor(BOOL* compose) {
    UIView* bar = gPrefs.compose ? ClickerBarIn(gComposeBars) : nil;
    if (bar) {
        *compose = YES;
        return bar;
    }
    *compose = NO;
    return ClickerBarIn(gHomeBars);
}

// How much of the bar is really showing: hidden or faded ancestors, clipping ancestors and the
// screen edge count.
static CGFloat ClickerAnchorVisibility(UIView* anchor, UIWindow* window, CGRect frame) {
    CGFloat alpha = 1;
    CGRect visible = frame;
    CALayer* wp = window.layer.presentationLayer ?: window.layer;
    for (UIView* v = anchor; v && v != window; v = v.superview) {
        if (v.hidden) {
            return 0;
        }
        CALayer* layer = v.layer.presentationLayer ?: v.layer;
        alpha *= layer.opacity;
        if (v != anchor && v.clipsToBounds) {
            visible = CGRectIntersection(visible, [layer convertRect:layer.bounds toLayer:wp]);
        }
    }
    visible = CGRectIntersection(visible, window.bounds);
    if (CGRectIsNull(visible) || frame.size.height <= 0) {
        return 0;
    }
    return alpha * visible.size.height / frame.size.height;
}

static BOOL ClickerChainAnimating(UIView* view, UIWindow* window) {
    for (UIView* v = view; v && v != window; v = v.superview) {
        if (v.layer.animationKeys.count > 0) {
            return YES;
        }
    }
    return NO;
}

// The home bar's width at rest, learned: the widest width it held still (no animation
// anywhere above it, fully shown) for half a second. When the Liquid Glass tab bar minimizes
// on scroll the bar shrinks and the character fades with it. 7.3.116 took the widest width
// ever seen (the bar grows while tapping it opens the composer, so that stuck); 7.3.118 took
// the window width (the bar shares its row with the + button, so it read as shrunk).
static CGFloat gRestWidth;
static CGFloat gStableWidth;
static NSInteger gStableFrames;
static CGFloat gRestWindowWidth;

static CGFloat ClickerHomeWidthFade(UIView* anchor, UIWindow* window, CGRect bar, CGFloat shown) {
    if (gRestWindowWidth != window.bounds.size.width) {
        gRestWindowWidth = window.bounds.size.width; // rotated: learn again
        gRestWidth = 0;
    }
    BOOL still = shown > 0.95 && !ClickerChainAnimating(anchor, window) && fabs(bar.size.width - gStableWidth) < 0.5;
    gStableFrames = still ? gStableFrames + 1 : 0;
    gStableWidth = bar.size.width;
    if (gStableFrames >= 30 && bar.size.width > gRestWidth) {
        gRestWidth = bar.size.width;
    }
    if (gRestWidth <= 0) {
        return 1;
    }
    // Writing in the bar widens it (340 → 400pt) and it can sit still that way, so the widest
    // rest width is not the usual one; only a real shrink (well under the widest) fades.
    // 7.3.121 faded from 75%, which left 340 of 400 half faded.
    CGFloat wide = bar.size.width / gRestWidth;
    return MAX(0, MIN(1, (wide - 0.6) / 0.15));
}

// MARK: Tab bar (other tabs, and the bottom dock)

// X's Liquid Glass tab bar row. On home the quick composer bar sits on top of it; on the other
// tabs there is no composer bar, so the character keeps the same spot by remembering where
// the bar was relative to this row.
static __weak UIView* gTabBar;
static NSUInteger gTabBarSearch;
static BOOL gBarOffsetKnown;
static CGRect gBarOffset; // home bar frame relative to the tab bar's origin
static CGFloat gLastFullX = NAN;

static UIView* ClickerFindView(UIView* view, NSString* className, int depth) {
    if (depth > 14) {
        return nil;
    }
    if ([NSStringFromClass(view.class) isEqualToString:className]) {
        return view;
    }
    for (UIView* sub in view.subviews) {
        UIView* found = ClickerFindView(sub, className, depth + 1);
        if (found) {
            return found;
        }
    }
    return nil;
}

static UIView* ClickerTabBar(UIWindow* window) {
    UIView* bar = gTabBar;
    if (bar && bar.window == window) {
        return bar;
    }
    // A tree walk; at most twice a second.
    if (gTabBarSearch++ % 30 != 0 || !window) {
        return nil;
    }
    bar = ClickerFindView(window, @"XNavigation.TabBarPlacementView", 0);
    gTabBar = bar;
    return bar;
}

static CGRect ClickerFrameIn(UIView* view, UIWindow* window) {
    CALayer* vl = view.layer.presentationLayer ?: view.layer;
    CALayer* wl = window.layer.presentationLayer ?: window.layer;
    return [vl convertRect:vl.bounds toLayer:wl];
}

// The selected tab, from the Liquid Glass tab bar (the Swift Int the tab labels read too).
static __weak UIView* gTabBarView;
static NSUInteger gTabBarViewSearch;

static NSInteger ClickerSelectedTab(UIWindow* window) {
    UIView* bar = gTabBarView;
    if (!bar || bar.window != window) {
        if (gTabBarViewSearch++ % 30 != 0 || !window) {
            return NSNotFound;
        }
        bar = ClickerFindView(window, @"XNavigation.TabBarView", 0);
        gTabBarView = bar;
    }
    Ivar field = bar ? class_getInstanceVariable(object_getClass(bar), "selectedIndex") : NULL;
    if (!field) {
        return NSNotFound;
    }
    return *(NSInteger*)((uint8_t*)(__bridge void*)bar + ivar_getOffset(field));
}

// Leaving the home tab hides the home bar while it stays in the window, which reads the same
// as scrolling it away, so the character went to the bottom dock on a tab switch (7.3.126).
// The home tab is learned as the one selected while the bar holds fully shown; from another
// tab being selected until the bar is fully back, the character follows the tab bar instead.
static NSInteger gHomeTab = NSNotFound;
static NSInteger gHomeTabSeen = NSNotFound;
static NSInteger gHomeTabFrames;
static BOOL gAwayFromHome;

static BOOL ClickerAwayFromHome(UIView* homeBar) {
    UIWindow* window = homeBar.window;
    NSInteger tab = ClickerSelectedTab(window);
    if (tab == NSNotFound) {
        return gAwayFromHome;
    }
    BOOL full = ClickerAnchorVisibility(homeBar, window, ClickerFrameIn(homeBar, window)) > 0.95;
    if (full) {
        gHomeTabFrames = tab == gHomeTabSeen ? gHomeTabFrames + 1 : 0;
        gHomeTabSeen = tab;
        if (gHomeTabFrames >= 30) {
            gHomeTab = tab;
        }
        if (tab == gHomeTab) {
            gAwayFromHome = NO;
        }
    } else {
        gHomeTabFrames = 0;
        if (gHomeTab != NSNotFound && tab != gHomeTab) {
            gAwayFromHome = YES;
        }
    }
    return gAwayFromHome;
}

static UIWindow* ClickerMainWindow(void) {
    UIWindow* w = gHost.window;
    if (w) {
        return w;
    }
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow* window in ((UIWindowScene*)scene).windows) {
            if (window.isKeyWindow) {
                return window;
            }
        }
    }
    return nil;
}

static void ClickerTick(void) {
    BOOL compose = NO;
    UIView* anchor = gPrefs.on ? ClickerCurrentAnchor(&compose) : nil;
    BOOL viaTabBar = NO;
    if (anchor && !compose && gPrefs.allTabs && ClickerAwayFromHome(anchor)) {
        // Another tab with the home bar still in the window, hidden.
        UIView* tabBar = ClickerTabBar(anchor.window);
        if (tabBar) {
            anchor = tabBar;
            viaTabBar = YES;
        }
    }
    if (!anchor && gPrefs.on && gPrefs.allTabs) {
        // Another tab: stand where the home bar would be, over the tab bar.
        anchor = ClickerTabBar(ClickerMainWindow());
        viaTabBar = anchor != nil;
    }
    if (!anchor) {
        // Nothing to follow: stop ticking until a bar comes back into a window
        // (didMoveToWindow) or the setting is turned on.
        ClickerHide();
        ClickerStopLink();
        return;
    }
    UIWindow* window = anchor.window;
    UIView* top = anchor;
    while (top.superview && top.superview != window) {
        top = top.superview;
    }
    if (top.superview != window) {
        ClickerHide();
        return;
    }

    if (!gHost) {
        gHost = [[NFBClickerView alloc] initWithFrame:CGRectZero];
    }
    NSArray* subviews = window.subviews;
    NSUInteger topIndex = [subviews indexOfObjectIdenticalTo:top];
    NSUInteger hostIndex = gHost.superview == window ? [subviews indexOfObjectIdenticalTo:gHost] : NSNotFound;
    if (hostIndex == NSNotFound || hostIndex != topIndex + 1) {
        [window insertSubview:gHost aboveSubview:top];
    }

    if (anchor != gLastAnchor) {
        gLastAnchor = anchor;
        gRestWidth = 0;
        gStableFrames = 0;
        gHost.dragging = NO;
    }
    gOnCompose = compose;
    CGRect bar = ClickerFrameIn(anchor, window);
    CGFloat shown = ClickerAnchorVisibility(anchor, window, bar);
    CGFloat visibility = compose || viaTabBar ? shown : shown * ClickerHomeWidthFade(anchor, window, bar, shown);
    // Faded to nearly nothing counts as gone, nearly opaque as fully there.
    visibility = visibility < 0.05 ? 0 : visibility > 0.95 ? 1 : visibility;

    // Remember where the home bar sits against the tab bar, for the other tabs.
    UIView* tabBar = compose ? nil : ClickerTabBar(window);
    if (!compose && !viaTabBar && tabBar && visibility >= 1) {
        CGRect t = ClickerFrameIn(tabBar, window);
        if (ClickerAnchorVisibility(tabBar, window, t) > 0.95) {
            gBarOffset = CGRectOffset(bar, -t.origin.x, -t.origin.y);
            gBarOffsetKnown = YES;
        }
    }
    if (viaTabBar) {
        // Where the home bar would be: remembered, or just above the tab bar.
        bar = gBarOffsetKnown ? CGRectOffset(gBarOffset, bar.origin.x, bar.origin.y)
                              : CGRectMake(bar.origin.x, bar.origin.y - 60, bar.size.width - 60, 48);
    }

    CGPoint feet;
    if (compose) {
        feet = CGPointMake(CGRectGetMidX(bar) + gPrefs.composeX, CGRectGetMinY(bar) - gPrefs.composeY);
    } else if (gPrefs.free) {
        feet = CGPointMake(gPrefs.freeX, window.bounds.size.height - gPrefs.freeY);
    } else {
        feet = CGPointMake(CGRectGetMidX(bar) + gPrefs.barX, CGRectGetMinY(bar) - gPrefs.barY);
        if (visibility >= 1) {
            gLastFullX = feet.x;
        }
        // The bars slide or shrink away on scroll: instead of leaving with them, the character
        // can settle on the bottom of the screen, keeping its place across.
        if (gPrefs.dock) {
            CGFloat bottom = window.bounds.size.height - gPrefs.dockY;
            CGFloat x = isnan(gLastFullX) ? feet.x : gLastFullX;
            feet = CGPointMake(x + (feet.x - x) * visibility, bottom + (feet.y - bottom) * visibility);
            visibility = 1;
        }
    }
    ClickerGeom g = ClickerGeometry(gPrefs.size);
    CGRect frame = CGRectMake(round(feet.x - g.width / 2), round(feet.y - g.zone - g.size), g.width, g.height);
    if (!CGRectEqualToRect(gHost.frame, frame)) {
        gHost.frame = frame;
    }
    if (gHostSize != gPrefs.size || gHostOnCompose != compose) {
        // Size changes the page layout; the compose flag turns typing on in the payload.
        gHostSize = gPrefs.size;
        gHostOnCompose = compose;
        [gHost pushData];
    }
    // A drag in progress keeps the character visible even if the bar moves under it.
    CGFloat alpha = gHost.dragging ? 1 : visibility;
    {
        // Only when something changes: which bar is followed, shown or not, a jump.
        static __weak UIView* trailAnchor;
        static BOOL trailVia, trailHidden;
        static CGRect trailFrame;
        BOOL hiddenNow = alpha < 0.02;
        BOOL jumped = hypot(CGRectGetMidX(frame) - CGRectGetMidX(trailFrame), CGRectGetMidY(frame) - CGRectGetMidY(trailFrame)) > 40;
        if (anchor != trailAnchor || viaTabBar != trailVia || hiddenNow != trailHidden || jumped) {
            ClickerTrail([NSString stringWithFormat:@"anchor=%@ viaTabBar=%d away=%d shown=%.2f visibility=%.2f alpha=%.2f frame=%@ bar=%@",
                                                    NSStringFromClass(anchor.class), viaTabBar, gAwayFromHome, shown, visibility, alpha,
                                                    NSStringFromCGRect(frame), NSStringFromCGRect(bar)]);
            trailAnchor = anchor;
            trailVia = viaTabBar;
            trailHidden = hiddenNow;
            trailFrame = frame;
        }
    }
    gHost.hidden = alpha < 0.02;
    gHost.alpha = alpha;
    [gHost sendArea];
    gClickerState = [NSString
        stringWithFormat:@"tabs=%d tab=%ld home=%ld away=%d dock=%d offset=%@ anchor=%@ compose=%d free=%d bar=%@ window=%@ visibility=%.2f host=%@ alpha=%.2f hidden=%d "
                         @"ready=%d dragging=%d mask=%ldx%ld hots=%lu char=%@#%ld restWidth=%.1f",
                         viaTabBar, (long)ClickerSelectedTab(window), (long)gHomeTab, gAwayFromHome, gPrefs.dock, gBarOffsetKnown ? NSStringFromCGRect(gBarOffset) : @"-",
                         NSStringFromClass(anchor.class), compose, gPrefs.free, NSStringFromCGRect(bar),
                         NSStringFromCGSize(window.bounds.size), visibility, NSStringFromCGRect(gHost.frame),
                         gHost.alpha, gHost.hidden, gHost.ready, gHost.dragging, (long)gHost.maskW,
                         (long)gHost.maskH, (unsigned long)gHost.hots.count,
                         gCharEntry.length ? gCharEntry : @"default", (long)gPrefs.charIndex, gRestWidth];
    ClickerAdjustPanelUpdate(window, compose);
}

static void ClickerAddBar(NSHashTable<UIView*>* __strong* table, UIView* bar) {
    if (!*table) {
        *table = [NSHashTable weakObjectsHashTable];
    }
    if (bar.window) {
        [*table addObject:bar];
    }
    if (gPrefs.on) {
        ClickerStartLink();
    }
}

static void ClickerPrefsChanged(void) {
    ClickerPrefs now = ReadClickerPrefs();
    ClickerPrefs old = gPrefs;
    if (gHost.dragging) {
        // The drag owns the position until it ends.
        now.barX = old.barX;
        now.barY = old.barY;
        now.freeX = old.freeX;
        now.freeY = old.freeY;
        now.composeX = old.composeX;
        now.composeY = old.composeY;
    }
    NSString* entry = [NFBClickerStore selectedEntry];
    BOOL charChanged = ![entry isEqualToString:gCharEntry] || now.charIndex != old.charIndex;
    gCharEntry = entry;
    gPrefs = now;
    if (charChanged || now.flip != old.flip || now.lock != old.lock || now.sound != old.sound ||
        now.typing != old.typing || now.bubbleX != old.bubbleX || now.bubbleY != old.bubbleY ||
        now.bubbleSize != old.bubbleSize || now.idle != old.idle) {
        [gHost pushData];
    }
    if (now.on) {
        ClickerStartLink();
    }
    ClickerTick();
    ClickerAdjustPanelRefresh();
}

// Typing in X while the character is on the composer toolbar.
// Also when writing straight in the home bar (the quick composer's own text view).
static void ClickerTextChanged(NSNotification* note) {
    if (!gPrefs.on || !gPrefs.typing || !gHost || gHost.hidden) {
        return;
    }
    UIView* field = note.object;
    if (![field isKindOfClass:[UIView class]] || field.window != gHost.window) {
        return;
    }
    UIView* anchor = gLastAnchor;
    if (!gOnCompose && !(anchor && [field isDescendantOfView:anchor])) {
        return;
    }
    [gHost typed];
}

// MARK: - Adjust panel

// Size and position sliders over the real timeline (or composer), so the character can be
// placed while looking at it. Each row also has -/+ for single points. Values go straight to
// the same settings the Clicker page shows.
typedef NS_ENUM(NSInteger, ClickerAdjustMode) {
    ClickerAdjustBar = 0,
    ClickerAdjustFree = 1,
    ClickerAdjustCompose = 2,
};

@interface NFBClickerAdjustPanel : UIView
@property (nonatomic) NSInteger mode;
@property (nonatomic) NSInteger tab; // 0 place, 1 speech bubble, 2 beat
@property (nonatomic) BOOL dock;
@property (nonatomic, strong) UILabel* title;
@property (nonatomic, strong) NSArray<NSString*>* keys;
@property (nonatomic, strong) NSMutableArray<UISlider*>* sliders;
@property (nonatomic, strong) NSMutableArray<UILabel*>* values;
- (void)configure:(NSInteger)mode dock:(BOOL)dock;
- (void)refresh;
- (CGFloat)wantedHeight;
@end

@implementation NFBClickerAdjustPanel

static NSString* ClickerText(NSString* key) {
    return [[BHTBundle sharedBundle] localizedStringForKey:key];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.mode = -1;
        self.layer.cornerRadius = 18;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        UIVisualEffectView* blur =
            [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        blur.frame = self.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:blur];
    }
    return self;
}

- (UIButton*)button:(NSString*)title action:(SEL)action tag:(NSInteger)tag {
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    b.tag = tag;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:34].active = YES;
    return b;
}

// The rows of one tab: setting key and its label.
- (NSArray<NSArray<NSString*>*>*)rowsFor:(NSInteger)mode tab:(NSInteger)tab {
    if (tab == 1) {
        return @[
            @[@"kemo_clicker_bubble_size", @"KEMO_CLICKER_ADJUST_SIZE"],
            @[@"kemo_clicker_bubble_x", @"KEMO_CLICKER_ADJUST_X"],
            @[@"kemo_clicker_bubble_y", @"KEMO_CLICKER_ADJUST_Y"],
        ];
    }
    if (tab == 2) {
        return @[@[@"kemo_clicker_beat_offset", @"KEMO_CLICKER_ADJUST_BEAT"]];
    }
    if (mode == ClickerAdjustCompose) {
        return @[@[kClickerSize, @"KEMO_CLICKER_ADJUST_SIZE"], @[kClickerComposeX, @"KEMO_CLICKER_ADJUST_X"],
                 @[kClickerComposeY, @"KEMO_CLICKER_ADJUST_Y"]];
    }
    if (mode == ClickerAdjustFree) {
        return @[@[kClickerSize, @"KEMO_CLICKER_ADJUST_SIZE"], @[kClickerFreeX, @"KEMO_CLICKER_ADJUST_X"],
                 @[kClickerFreeY, @"KEMO_CLICKER_ADJUST_Y"]];
    }
    NSMutableArray* rows = [@[@[kClickerSize, @"KEMO_CLICKER_ADJUST_SIZE"], @[kClickerBarX, @"KEMO_CLICKER_ADJUST_X"],
                              @[kClickerBarY, @"KEMO_CLICKER_ADJUST_Y"]] mutableCopy];
    if (self.dock) {
        [rows addObject:@[@"kemo_clicker_dock_y", @"KEMO_CLICKER_ADJUST_DOCK"]];
    }
    return rows;
}

- (CGFloat)wantedHeight {
    return 12 + 28 + 6 + 32 + 6 + (CGFloat)self.keys.count * 40 + 10;
}

- (void)configure:(NSInteger)mode dock:(BOOL)dock {
    self.mode = mode;
    self.dock = dock;
    for (UIView* v in self.subviews.copy) {
        if (![v isKindOfClass:[UIVisualEffectView class]]) {
            [v removeFromSuperview];
        }
    }
    NSString* titleKey = mode == ClickerAdjustCompose ? @"KEMO_CLICKER_ADJUST_COMPOSE"
                         : mode == ClickerAdjustFree  ? @"KEMO_CLICKER_ADJUST_FREE"
                                                      : @"KEMO_CLICKER_ADJUST_BAR";
    NSArray* rowsSpec = [self rowsFor:mode tab:self.tab];
    NSMutableArray* keys = [NSMutableArray array];
    for (NSArray* r in rowsSpec) {
        [keys addObject:r[0]];
    }
    self.keys = keys;
    self.sliders = [NSMutableArray array];
    self.values = [NSMutableArray array];

    UIStackView* rows = [[UIStackView alloc] init];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 6;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [rows.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
        [rows.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
    ]];

    UIStackView* head = [[UIStackView alloc] init];
    head.axis = UILayoutConstraintAxisHorizontal;
    UILabel* title = [UILabel new];
    title.text = ClickerText(titleKey);
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.title = title;
    UIButton* done = [UIButton buttonWithType:UIButtonTypeSystem];
    [done setTitle:ClickerText(@"KEMO_CLICKER_ADJUST_DONE") forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [done addTarget:self action:@selector(done) forControlEvents:UIControlEventTouchUpInside];
    [head addArrangedSubview:title];
    [head addArrangedSubview:done];
    [head.heightAnchor constraintEqualToConstant:28].active = YES;
    [rows addArrangedSubview:head];

    UISegmentedControl* tabs = [[UISegmentedControl alloc] initWithItems:@[
        ClickerText(@"KEMO_CLICKER_ADJUST_TAB_PLACE"), ClickerText(@"KEMO_CLICKER_ADJUST_TAB_BUBBLE"),
        ClickerText(@"KEMO_CLICKER_ADJUST_TAB_BEAT")
    ]];
    tabs.selectedSegmentIndex = self.tab;
    [tabs addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
    [tabs.heightAnchor constraintEqualToConstant:32].active = YES;
    [rows addArrangedSubview:tabs];

    for (NSUInteger i = 0; i < keys.count; i++) {
        NSDictionary* entry = [BHTSettings settingForKey:keys[i]];
        UIStackView* row = [[UIStackView alloc] init];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 4;
        [row.heightAnchor constraintEqualToConstant:34].active = YES;
        UILabel* name = [UILabel new];
        name.text = ClickerText(rowsSpec[i][1]);
        name.font = [UIFont systemFontOfSize:13];
        name.adjustsFontSizeToFitWidth = YES;
        [name.widthAnchor constraintEqualToConstant:40].active = YES;
        UISlider* slider = [UISlider new];
        slider.minimumValue = [entry[@"min"] floatValue];
        slider.maximumValue = [entry[@"max"] floatValue];
        slider.tag = i;
        [slider addTarget:self action:@selector(slid:) forControlEvents:UIControlEventValueChanged];
        UILabel* value = [UILabel new];
        value.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
        value.textAlignment = NSTextAlignmentRight;
        value.adjustsFontSizeToFitWidth = YES;
        [value.widthAnchor constraintEqualToConstant:50].active = YES;
        [row addArrangedSubview:name];
        [row addArrangedSubview:[self button:@"−" action:@selector(step:) tag:-(NSInteger)(i + 1)]];
        [row addArrangedSubview:slider];
        [row addArrangedSubview:[self button:@"+" action:@selector(step:) tag:(NSInteger)(i + 1)]];
        [row addArrangedSubview:value];
        [rows addArrangedSubview:row];
        [self.sliders addObject:slider];
        [self.values addObject:value];
    }
    [self refresh];
}

- (void)tabChanged:(UISegmentedControl*)tabs {
    self.tab = tabs.selectedSegmentIndex;
    [self configure:self.mode dock:self.dock];
}

- (NSString*)shown:(NSInteger)value index:(NSUInteger)i {
    NSString* unit = [BHTSettings settingForKey:self.keys[i]][@"unit"] ?: @"";
    return [NSString stringWithFormat:@"%ld%@", (long)value, unit];
}

- (void)write:(NSInteger)value index:(NSUInteger)i {
    UISlider* slider = self.sliders[i];
    value = MAX((NSInteger)slider.minimumValue, MIN((NSInteger)slider.maximumValue, value));
    [[NSUserDefaults standardUserDefaults] setInteger:value forKey:self.keys[i]];
    self.values[i].text = [self shown:value index:i];
}

- (void)slid:(UISlider*)slider {
    [self write:lroundf(slider.value) index:(NSUInteger)slider.tag];
}

- (void)step:(UIButton*)button {
    NSUInteger i = (NSUInteger)(labs(button.tag) - 1);
    NSInteger now = [BHTSettings integerForKey:self.keys[i]];
    [self write:now + (button.tag > 0 ? 1 : -1) index:i];
    self.sliders[i].value = [BHTSettings integerForKey:self.keys[i]];
}

- (void)refresh {
    for (NSUInteger i = 0; i < self.keys.count; i++) {
        NSInteger v = [BHTSettings integerForKey:self.keys[i]];
        if (!self.sliders[i].tracking) {
            self.sliders[i].value = v;
        }
        self.values[i].text = [self shown:v index:i];
    }
}

- (void)done {
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kClickerAdjust];
    [self removeFromSuperview];
}

@end

static NFBClickerAdjustPanel* gPanel;

static void ClickerAdjustPanelRemove(void) {
    [gPanel removeFromSuperview];
}

static void ClickerAdjustPanelUpdate(UIWindow* window, BOOL compose) {
    if (!gPrefs.adjust || !gHost || gHost.hidden) {
        ClickerAdjustPanelRemove();
        return;
    }
    if (!gPanel) {
        gPanel = [[NFBClickerAdjustPanel alloc] initWithFrame:CGRectZero];
    }
    NSInteger mode = compose ? ClickerAdjustCompose : gPrefs.free ? ClickerAdjustFree : ClickerAdjustBar;
    BOOL dock = gPrefs.dock && !compose && !gPrefs.free;
    if (gPanel.mode != mode || gPanel.dock != dock) {
        [gPanel configure:mode dock:dock];
    }
    if (gPanel.superview != window) {
        [window addSubview:gPanel];
    } else if (window.subviews.lastObject != gPanel) {
        [window bringSubviewToFront:gPanel];
    }
    CGFloat width = MIN(window.bounds.size.width - 24, 420);
    CGRect frame = CGRectMake(round((window.bounds.size.width - width) / 2), window.safeAreaInsets.top + 8, width,
                              [gPanel wantedHeight]);
    if (!CGRectEqualToRect(gPanel.frame, frame)) {
        gPanel.frame = frame;
    }
}

// Settings changed (a slider here, or the page): keep the numbers in step.
static void ClickerAdjustPanelRefresh(void) {
    if (gPanel.superview) {
        [gPanel refresh];
    }
}

// MARK: - For the other files

// Showing on screen now (a bar is up and the character is drawn).
BOOL NFBClickerVisible(void) {
    return gPrefs.on && gHost && gHost.ready && !gHost.hidden && gHost.superview;
}

// main.js reactTo('music', {kind: 'beat', strength, interval}) (ClickerMusic.x).
void NFBClickerBeat(double strength, double interval) {
    if (!NFBClickerVisible()) {
        return;
    }
    [gHost js:[NSString stringWithFormat:@"window.__clk&&__clk.emit('react',{kind:'beat',strength:%.3f,interval:%.3f})",
                                         MAX(0.05, MIN(1.0, strength)), MAX(0.2, MIN(2.0, interval))]];
}

// A time reminder (NFBClickerRemind) as main.js sends it: pet.js shows the reminder icon or the
// character's own line for it, and answers when it is tapped.
BOOL NFBClickerRemindShow(NSDictionary* reminder) {
    if (!NFBClickerVisible() || ![reminder isKindOfClass:[NSDictionary class]]) {
        return NO;
    }
    [gHost emit:@"remind" value:reminder];
    ClickerLog([NSString stringWithFormat:@"remind %@ %@", reminder[@"kind"], reminder[@"time"]]);
    return YES;
}

void NFBClickerLog(NSString* line) {
    ClickerLog(line);
}

// The character says it in its speech bubble (with floating notes for music). NO when it is
// not on screen.
static BOOL ClickerSpeak(NSString* text, BOOL music) {
    if (text.length == 0 || !NFBClickerVisible()) {
        return NO;
    }
    // The Spotify mark goes in front of the title.
    static NSString* mark;
    if (music && !mark) {
        NSData* png = [NSData dataWithContentsOfURL:[[BHTBundle sharedBundle] pathForFile:@"nfb_spotify_logo.png"]];
        mark = png.length ? [@"data:image/png;base64," stringByAppendingString:[png base64EncodedStringWithOptions:0]] : @"";
    }
    [gHost js:[NSString stringWithFormat:@"window.__clkSay&&__clkSay(%@,%@,%@)", ClickerJSON(text), music ? @"true" : @"false",
                                         ClickerJSON(music ? mark : @"")]];
    ClickerLog([@"say " stringByAppendingString:text]);
    return YES;
}

// A plain notice (the D-day of HeaderLyrics.x).
BOOL NFBClickerNotice(NSString* text) {
    return ClickerSpeak(text, NO);
}

// A song change (HeaderLyrics.x), when the character is set to tell.
BOOL NFBClickerSay(NSString* text, BOOL music) {
    return [BHTSettings boolForKey:@"kemo_clicker_spotify"] && ClickerSpeak(text, music);
}

// Pull to refresh: held down while the timeline loads, let go when it is done, like a long
// press on the character (pet.js press() / release()).
static BOOL gRefreshHeld;

static void ClickerRefresh(BOOL loading) {
    if (loading) {
        if (!NFBClickerVisible() || ![BHTSettings boolForKey:@"kemo_clicker_refresh"]) {
            return;
        }
        gRefreshHeld = YES;
        [gHost js:@"window.__clkPress&&__clkPress(true)"];
        // Never stay held if the end is missed.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gRefreshHeld) {
                gRefreshHeld = NO;
                [gHost js:@"window.__clkPress&&__clkPress(false)"];
            }
        });
    } else if (gRefreshHeld) {
        gRefreshHeld = NO;
        [gHost js:@"window.__clkPress&&__clkPress(false)"];
    }
}

extern NSString* NFBClickerMusicDebugText(void);

NSString* NFBClickerDebugText(void) {
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"on=%d adjust=%d homeBars=%lu composeBars=%lu link=%d%c", gPrefs.on, gPrefs.adjust,
                      (unsigned long)gHomeBars.allObjects.count, (unsigned long)gComposeBars.allObjects.count,
                      gLink != nil, 10];
    [out appendFormat:@"%@%c%@%c%@", gClickerState, 10, NFBClickerMusicDebugText(), 10, [NFBClickerRemind debugText]];
    for (NSString* line in gClickerTrail) {
        [out appendFormat:@"%c  trail %@", 10, line];
    }
    [out appendFormat:@"%c", 10];
    for (NSString* line in gClickerLog) {
        [out appendFormat:@"  %@%c", line, 10];
    }
    return out;
}

%hook _TtC13QuickComposer21QuickComposerSlotView

- (void)didMoveToWindow {
    %orig;
    ClickerAddBar(&gHomeBars, self);
}

%end

// The composer's bottom row is TFNButtonBarView in the classic composer and
// TCRComposerToolbarView in the redesign; ask the controller for whichever it has.
static void ClickerComposeBars(UIViewController* controller) {
    for (NSString* name in @[@"composerToolbarView", @"buttonBarView"]) {
        SEL sel = NSSelectorFromString(name);
        if (![controller respondsToSelector:sel]) {
            continue;
        }
        UIView* bar = ((id(*)(id, SEL))objc_msgSend)(controller, sel);
        if ([bar isKindOfClass:[UIView class]] && bar.window) {
            ClickerAddBar(&gComposeBars, bar);
        }
    }
}

%hook T1TweetComposeViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    ClickerComposeBars(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    ClickerComposeBars(self);
}

%end

%hook TFNPullToRefreshControl

- (void)_setStatus:(unsigned long long)status fromScrolling:(BOOL)fromScrolling {
    BOOL wasLoading = [self loading];
    %orig;
    if (status == 1 && !wasLoading && fromScrolling) {
        ClickerRefresh(YES);
    } else if (status == 0 && wasLoading) {
        ClickerRefresh(NO);
    }
}

%end

%hook TCRComposerToolbarView

- (void)didMoveToWindow {
    %orig;
    ClickerAddBar(&gComposeBars, self);
}

%end

%ctor {
    dispatch_async(dispatch_get_main_queue(), ^{
        ClickerPrefsChanged();
        [NFBClickerRemind start];
    });
    // queue:nil, never the main queue (7.3.79, 7.3.86); the work hops to main itself.
    NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSUserDefaultsDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification* note) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            ClickerPrefsChanged();
                        });
                    }];
    for (NSNotificationName name in @[UITextViewTextDidChangeNotification, UITextFieldTextDidChangeNotification]) {
        [center addObserverForName:name
                            object:nil
                             queue:nil
                        usingBlock:^(NSNotification* note) {
                            if ([NSThread isMainThread]) {
                                ClickerTextChanged(note);
                            } else {
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    ClickerTextChanged(note);
                                });
                            }
                        }];
    }
    %init;
}
