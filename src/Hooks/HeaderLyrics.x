//
//  HeaderLyrics.x
//  NeoFreeBird
//

#import "Core/BHTEvents.h"
#import "Core/BHTLyricText.h"
#import "Core/BHTLyrics.h"
#import "Core/BHTSpotify.h"
#import "HookHelpers.h"

// MARK: - Header logo, lyrics and Spotify

// The home logo sits at the right end of the top bar (mirroring the profile button), with
// the live Spotify lyrics in the space to its left. The Spotify now-playing check lives here
// too and talks to Spotify, not to X. (Until 7.3.239 the logo also "talked" in a speech
// bubble; the clicker character says those notices now.)

extern UIImageView* HeaderLogoInWindow(UIWindow* window);
extern BOOL NFBIsHomeLogo(UIView* view);
extern NSString* NFBHomeLogoDebugText(UIWindow* window);
extern UIWindow* NFBKeyWindow(void);
extern void NFBRecentTick(void);
extern BOOL NFBClickerVisible(void);
extern BOOL NFBClickerNotice(NSString* text);
extern BOOL NFBClickerSay(NSString* text, BOOL music);
extern void NFBClickerMusicUpdate(NSString* title, NSString* artist);

static const CGFloat kEdgeMargin = 20.0;
static const CGFloat kLeftLimit = 72.0; // profile button and a little air

// The key is from the time of the speech bubble; it is only about the logo's place now.
static BOOL LogoAtRight(void) {
    return [BHTSettings boolForKey:@"kemo_header_bubble"];
}

// The lyrics live inside a host strip that follows the logo: when the top bar slides away
// or fades while scrolling, the host moves and fades with it.
@interface NFBHeaderFollow : NSObject
@property (nonatomic, strong) CADisplayLink* link;
@property (nonatomic, weak) UIView* host;
@property (nonatomic, weak) UIView* logo;
@property (nonatomic, assign) CGFloat baseLogoX;
@property (nonatomic, assign) CGFloat baseHostX;
- (void)step:(CADisplayLink*)link;
@end

@implementation NFBHeaderFollow

- (void)step:(CADisplayLink*)link {
    UIView* host = self.host;
    UIView* logo = self.logo;
    UIWindow* window = host.window;
    if (!host || !logo || !logo.window || !window) {
        [self stop];
        [host removeFromSuperview];
        return;
    }
    CGFloat alpha = 1;
    for (UIView* view = logo; view; view = view.superview) {
        if (view.hidden) {
            alpha = 0;
            break;
        }
        alpha *= view.alpha;
    }
    CGRect logoFrame = [window convertRect:logo.bounds fromView:logo];
    host.alpha = alpha;
    host.center = CGPointMake(self.baseHostX + (CGRectGetMidX(logoFrame) - self.baseLogoX),
                              CGRectGetMidY(logoFrame));
}

- (void)attachHost:(UIView*)host logo:(UIView*)logo {
    self.host = host;
    self.logo = logo;
    UIWindow* window = host.window;
    self.baseLogoX = window ? CGRectGetMidX([window convertRect:logo.bounds fromView:logo]) : 0;
    self.baseHostX = host.center.x;
    if (!self.link) {
        self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
        [self.link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)stop {
    [self.link invalidate];
    self.link = nil;
}

@end

// MARK: Tab bar badges

static NSInteger FirstInteger(NSString* text) {
    if (text.length == 0) {
        return 0;
    }
    NSScanner* scanner = [NSScanner scannerWithString:text];
    NSCharacterSet* digits = [NSCharacterSet decimalDigitCharacterSet];
    [scanner scanUpToCharactersFromSet:digits intoString:nil];
    NSInteger value = 0;
    return [scanner scanInteger:&value] ? value : 0;
}

// Only X's own tab bar says unread numbers. Until 7.3.173 any labelled view in
// the bottom strip counted, and timeline rows parked below the screen did too:
// a tweet saying "Terminal Notifications ... iOS27+" read as 27 notifications,
// "ChatGPT ... $25,000" as 25 DMs, and the dock then saved those numbers.
static BOOL InTabBar(UIView* view, UIWindow* window) {
    for (UIView* v = view; v && v != window; v = v.superview) {
        if ([v isKindOfClass:[UITableViewCell class]] || [v isKindOfClass:[UICollectionViewCell class]]) {
            return NO;
        }
        NSString* name = NSStringFromClass(v.class);
        if ([name hasPrefix:@"NFB"]) {
            return NO;
        }
        if ([name containsString:@"TabBar"]) {
            return YES;
        }
    }
    return NO;
}

// The notifications tab's unread number as the tab bar shows it right now, read from its
// accessibility text (-1 when the tab bar is not where it can be read). The account dock
// uses it for the account in use, whose number X's account list does not give.
NSInteger NFBTabNotificationCount(UIWindow* window) {
    if (!window) {
        return -1;
    }
    NSArray* dmWords = @[ @"쪽지", @"메시지", @"DM", @"Messages", @"Message", @"Chat", @"채팅", @"メッセージ", @"チャット" ];
    NSArray* notificationWords = @[ @"알림", @"Notifications", @"通知", @"お知らせ" ];
    BOOL (^says)(NSString*, NSArray*) = ^BOOL(NSString* label, NSArray* words) {
        for (NSString* word in words) {
            if ([label localizedCaseInsensitiveContainsString:word]) {
                return YES;
            }
        }
        return NO;
    };
    NSInteger found = -1;
    CGFloat bottomEdge = CGRectGetHeight(window.bounds) - 160;

    NSMutableArray<UIView*>* queue = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 6000) {
        UIView* view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        NSString* label = view.accessibilityLabel;
        CGRect inWindow = label.length > 0 && view.window ? [window convertRect:view.bounds fromView:view] : CGRectNull;
        if (label.length > 0 && view.window && CGRectGetMinY(inWindow) > bottomEdge &&
            CGRectGetMinY(inWindow) < CGRectGetHeight(window.bounds) && InTabBar(view, window) &&
            !says(label, dmWords) && says(label, notificationWords)) {
            NSString* source = view.accessibilityValue.length > 0 ? view.accessibilityValue : label;
            NSInteger count = FirstInteger(source);
            // A badge with words but no number ("새 항목.") is a dot: one thing new.
            if (count == 0 && view.accessibilityValue.length > 0) {
                count = 1;
            }
            found = MAX(found, count);
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return found;
}

static NSString* gLogoShiftDebug;
static NSString* gSpotifyLog;

static NSString* LyricsDebugLine(void);

NSString* NFBHeaderDebugText(void) {
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"logoAtRight=%d dday=%d spotify=%d interval=%ld%c",
                      LogoAtRight(),
                      [BHTSettings boolForKey:@"kemo_bubble_dday"],
                      [BHTSettings boolForKey:@"kemo_bubble_spotify"],
                      (long)[BHTSettings integerForKey:@"kemo_bubble_spotify_interval"], 10];
    [out appendFormat:@"logoShift: %@%c", gLogoShiftDebug, 10];
    [out appendFormat:@"homeLogo: %@%c", NFBHomeLogoDebugText(NFBKeyWindow()), 10];
    [out appendFormat:@"spotify: connected=%d last=%@%c", [BHTSpotify shared].isConnected, gSpotifyLog, 10];
    [out appendFormat:@"%@%c", LyricsDebugLine(), 10];
    [out appendFormat:@"mediaOnly=%d%c", [BHTSettings boolForKey:@"kemo_media_only"], 10];
    return out;
}

// MARK: D-day

// Said by the clicker character, once a day, the first time it is on screen.
static void CheckDDay(void) {
    if (![BHTSettings boolForKey:@"kemo_bubble_dday"] || !NFBClickerVisible()) {
        return;
    }
    static NSDateFormatter* formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"yyyy-MM-dd";
    }
    NSString* today = [formatter stringFromDate:[NSDate date]];
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if ([[defaults stringForKey:@"nfb_bubble_dday_day"] isEqualToString:today]) {
        return;
    }
    NSMutableArray<NSString*>* parts = [NSMutableArray array];
    for (NSDictionary* event in [BHTEvents upcoming:4]) {
        NSInteger days = [BHTEvents daysUntil:[NSDate dateWithTimeIntervalSince1970:[event[@"time"] doubleValue]]];
        if (days == 0) {
            [parts addObject:[NSString stringWithFormat:@"오늘 D-Day · %@", event[@"name"]]];
        } else if (days == 1) {
            [parts addObject:[NSString stringWithFormat:@"내일 D-1 · %@", event[@"name"]]];
        }
    }
    if (parts.count == 0 || NFBClickerNotice([parts componentsJoinedByString:@" / "])) {
        [defaults setObject:today forKey:@"nfb_bubble_dday_day"];
    }
}

// MARK: Lyrics

// The song's timed lyrics come once per song (BHTLyrics asks BiniLyrics, Musixmatch, Unison,
// then LRCLIB). Where Spotify is in the song is its last answer plus the time since, so the
// lyrics move on time between the checks (every 5 seconds), and each check sets the clock right.

static NSString* gLyricKey;                  // the song the lyrics below belong to
static NSArray<BHTLyricLine*>* gLyricLines;  // nil while unknown or when there are none
static NSUInteger gLyricGeneration;          // a late answer for an old song is dropped
static NSString* gLyricLog = @"-";
// What is on screen: ((line * 2 + pause) * 32) + page, or -1 for nothing.
static NSInteger gLyricSlot = -1;
static BHTLyricPage* gLyricPage;             // the page of that slot
// The pages of each line (key: line * 2 + pause) for the room they were cut for.
static NSMutableDictionary<NSNumber*, NSArray<BHTLyricPage*>*>* gLyricPages;
static CGFloat gLyricPagesRoom;

// Shown a moment early: the answer is a little old by the time it arrives.
static const NSTimeInterval kLyricLead = 0.2;
// A pause this long between two lines shows notes instead of holding the last line.
static const NSTimeInterval kLyricBreak = 3.0;
static NSString* const kLyricsHiddenKey = @"kemo_lyrics_hidden";

static BOOL LyricsEnabled(void) {
    return [BHTSettings boolForKey:@"kemo_bubble_lyrics"];
}

// Tapping the lyrics turns them off (a small note stays to turn them on again).
static BOOL LyricsHidden(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kLyricsHiddenKey];
}

// Where Spotify is in the song right now.
static NSTimeInterval LyricsClock(void) {
    BHTSpotify* spotify = [BHTSpotify shared];
    return spotify.lastProgress - [spotify.lastAnswerAt timeIntervalSinceNow] + kLyricLead;
}

// MARK: Lyric line view

// The line sits right of the profile picture, in the empty part of the top bar, as plain
// text. Like karaoke, the accent colour fills it as it is sung: word by word when the source
// times words, else spread evenly over the line's letters. Kanji get furigana. A line too
// wide for the space is cut into pages shown one after another, like lines of their own.

static const NSInteger kLyricHostTag = 0x4E464C59;
static const NSInteger kLyricStageTag = 0x4E464C5A;
static const NSInteger kLyricLineTag = 0x4E464C5B;
static const NSInteger kLyricOffTag = 0x4E464C5C;
static const CGFloat kLyricHeight = 40.0;

// The unsung text takes the theme's own text colour, faint; the sung part the accent.
// The faintness is applied when drawing, after the colour is resolved (see BHTLyricTextView).
static const CGFloat kLyricDimAlpha = 0.32;
static UIColor* LyricTextColor(void) {
    UIColor* text = nil;
    id settings = [objc_getClass("TAEColorSettings") respondsToSelector:@selector(sharedSettings)]
                      ? [objc_getClass("TAEColorSettings") performSelector:@selector(sharedSettings)]
                      : nil;
    id info = [settings respondsToSelector:@selector(currentColorPalette)]
                  ? [settings performSelector:@selector(currentColorPalette)]
                  : nil;
    id palette = [info respondsToSelector:@selector(colorPalette)] ? [info performSelector:@selector(colorPalette)] : nil;
    if ([palette respondsToSelector:@selector(textColor)]) {
        id color = [palette performSelector:@selector(textColor)];
        text = [color isKindOfClass:[UIColor class]] ? color : nil;
    }
    return text ?: [UIColor labelColor];
}

static UIColor* LyricDimColor(void) {
    UIWindow* window = NFBKeyWindow();
    UIColor* color = LyricTextColor();
    if (window) {
        color = [color resolvedColorWithTraitCollection:window.traitCollection];
    }
    return [color colorWithAlphaComponent:kLyricDimAlpha];
}

@interface NFBLyricLineView : UIView
@property (nonatomic, strong) BHTLyricPage* page;
@property (nonatomic, strong) BHTLyricTextView* fill;
@property (nonatomic, strong) CALayer* fillMask;
@property (nonatomic, assign) NSInteger slot;
@property (nonatomic, copy) NSArray<NSValue*>* spans; // x from and to of each word
@end

@implementation NFBLyricLineView
@end

static NFBLyricLineView* MakeLyricLineView(BHTLyricPage* page, NSInteger slot, CGSize size) {
    NFBLyricLineView* view = [[NFBLyricLineView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    view.tag = kLyricLineTag;
    view.userInteractionEnabled = NO;
    view.page = page;
    view.slot = slot;
    BHTLyricTextView* base = [[BHTLyricTextView alloc] initWithPage:page
                                                              color:LyricTextColor()
                                                              alpha:kLyricDimAlpha
                                                             height:size.height];
    BHTLyricTextView* fill = [[BHTLyricTextView alloc] initWithPage:page
                                                              color:CurrentAccentColor()
                                                              alpha:1
                                                             height:size.height];
    view.fill = fill;
    view.fillMask = [CALayer layer];
    view.fillMask.backgroundColor = [UIColor blackColor].CGColor;
    view.fillMask.frame = CGRectMake(0, 0, 0, size.height);
    fill.layer.mask = view.fillMask;
    [view addSubview:base];
    [view addSubview:fill];
    NSMutableArray<NSValue*>* spans = [NSMutableArray array];
    for (NSValue* value in page.ranges) {
        NSRange r = value.rangeValue;
        [spans addObject:[NSValue valueWithCGPoint:CGPointMake([base offsetForIndex:r.location],
                                                               [base offsetForIndex:NSMaxRange(r)])]];
    }
    view.spans = spans;
    return view;
}

// How far along the page the fill has got at `at`.
static CGFloat LyricFilled(NFBLyricLineView* view, NSTimeInterval at) {
    NSArray<BHTLyricWord*>* words = view.page.words;
    CGFloat x = 0;
    for (NSUInteger k = 0; k < words.count && k < view.spans.count; k++) {
        BHTLyricWord* word = words[k];
        CGPoint span = view.spans[k].CGPointValue;
        if (at < word.start) {
            break;
        }
        NSTimeInterval end = word.end > word.start ? word.end : word.start + 0.3;
        if (at < end) {
            return span.x + (span.y - span.x) * (at - word.start) / (end - word.start);
        }
        x = span.y;
    }
    return x;
}

// Every frame: how far the line is filled.
static void UpdateLyricFill(UIView* host) {
    UIView* stage = [host viewWithTag:kLyricStageTag];
    if (!stage) {
        return;
    }
    NFBLyricLineView* view = (NFBLyricLineView*)[stage viewWithTag:kLyricLineTag];
    if (![view isKindOfClass:[NFBLyricLineView class]]) {
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    view.fillMask.frame = CGRectMake(0, 0, ceil(LyricFilled(view, LyricsClock())), CGRectGetHeight(view.bounds));
    [CATransaction commit];
}

static void RenderLyric(void);

@interface NFBLyricFollow : NFBHeaderFollow
@end

@implementation NFBLyricFollow
- (void)step:(CADisplayLink*)link {
    [super step:link];
    if (self.host) {
        UpdateLyricFill(self.host);
    }
}

- (void)tapped:(UITapGestureRecognizer*)tap {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:!LyricsHidden() forKey:kLyricsHiddenKey];
    if ([BHTSettings boolForKey:@"kemo_haptics"]) {
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    }
    RenderLyric();
}
@end

static NFBLyricFollow* gLyricFollow;

// What is left while the lyrics are off: a small note to tap.
static UIView* MakeLyricOffView(CGSize size) {
    UIView* view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    view.tag = kLyricOffTag;
    view.userInteractionEnabled = NO;
    UILabel* note = [UILabel new];
    note.text = @"♪";
    note.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    note.textAlignment = NSTextAlignmentCenter;
    note.textColor = [LyricDimColor() colorWithAlphaComponent:0.55];
    note.frame = CGRectMake(0, (size.height - 22) / 2, 22, 22);
    note.layer.cornerRadius = 11;
    note.layer.borderWidth = 1.5;
    note.layer.borderColor = [LyricDimColor() colorWithAlphaComponent:0.35].CGColor;
    [view addSubview:note];
    UILabel* label = [UILabel new];
    label.text = @"가사 꺼짐";
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    label.textColor = [LyricDimColor() colorWithAlphaComponent:0.55];
    label.frame = CGRectMake(28, 0, size.width - 28, size.height);
    [view addSubview:label];
    return view;
}

// The rise of a new line and the roll away of the old one, as on a karaoke screen.
static void SwapLyricViews(UIView* stage, UIView* old, UIView* view) {
    [stage addSubview:view];
    if (old) {
        old.tag = 0;
        [UIView animateWithDuration:0.3
            delay:0
            options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
            animations:^{
                old.alpha = 0;
                old.transform = CGAffineTransformMakeTranslation(0, -14);
            }
            completion:^(BOOL finished) {
                [old removeFromSuperview];
            }];
    }
    view.alpha = 0;
    view.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:0.45
                          delay:old ? 0.05 : 0
         usingSpringWithDamping:0.8
          initialSpringVelocity:0
                        options:0
                     animations:^{
                         view.alpha = 1;
                         view.transform = CGAffineTransformIdentity;
                     }
                     completion:nil];
}

// Where the things at the left of the top bar end, in window points: the profile picture,
// and in the A/B unified mode the pair of pictures and the glass capsule round them
// (UnifiedHomeSign.x). Measured from what is on screen, at most twice a second.
static CGFloat LyricLeftEdge(UIWindow* window, UIView* logo) {
    static CGFloat edge;
    static CFAbsoluteTime measuredAt;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (edge > 0 && now - measuredAt < 0.5) {
        return edge;
    }
    measuredAt = now;
    // UIKit's bar up to X 12.44; from 12.48 X draws its own (XNavigation's NavigationBarView).
    // Without this the search found no bar there and the lyrics ran over the unified pair.
    static Class ownBarClass;
    static dispatch_once_t ownBarOnce;
    dispatch_once(&ownBarOnce, ^{
        ownBarClass = NSClassFromString(@"_TtC11XNavigation17NavigationBarView");
    });
    UIView* bar = logo.superview;
    while (bar && ![bar isKindOfClass:[UINavigationBar class]] && !(ownBarClass && [bar isKindOfClass:ownBarClass])) {
        bar = bar.superview;
    }
    CGRect logoFrame = [window convertRect:logo.bounds fromView:logo];
    CGFloat midY = CGRectGetMidY(logoFrame);
    CGFloat found = 0;
    if (bar) {
        NSMutableArray<UIView*>* queue = [NSMutableArray arrayWithObject:bar];
        NSUInteger visited = 0;
        while (queue.count && visited < 600) {
            UIView* view = queue.lastObject;
            [queue removeLastObject];
            visited++;
            if (view.hidden || view.alpha < 0.05 || view == logo) {
                continue;
            }
            if (view != bar) {
                CGRect frame = [window convertRect:view.bounds fromView:view];
                // Small things on the left half, level with the logo: pictures, capsules, badges.
                BOOL level = CGRectGetMinY(frame) < midY && CGRectGetMaxY(frame) > midY;
                BOOL small = CGRectGetWidth(frame) >= 12 && CGRectGetWidth(frame) <= 160 && CGRectGetHeight(frame) <= 60;
                if (level && small && CGRectGetMaxX(frame) < CGRectGetWidth(window.bounds) / 2 &&
                    ([view isKindOfClass:[UIImageView class]] || [view isKindOfClass:[UIVisualEffectView class]] ||
                     [view isKindOfClass:[UIControl class]] || view.layer.contents)) {
                    found = MAX(found, CGRectGetMaxX(frame));
                }
            }
            [queue addObjectsFromArray:view.subviews];
        }
    }
    edge = found > 0 ? found + 8 : kLeftLimit - 4;
    return edge;
}

// The space between the things at the left of the top bar and the logo, in window points
// (empty when the logo is not on screen).
static CGRect LyricRoom(UIWindow* window, UIImageView* logo) {
    if (!window || !logo.window) {
        return CGRectZero;
    }
    CGRect logoFrame = [window convertRect:logo.bounds fromView:logo];
    CGFloat left = MAX(kLeftLimit - 4, LyricLeftEdge(window, logo));
    CGFloat right = CGRectGetMinX(logoFrame) - 6;
    if (right - left < 60) {
        return CGRectZero;
    }
    return CGRectMake(left, CGRectGetMidY(logoFrame) - kLyricHeight / 2, right - left, kLyricHeight);
}

// Puts gLyricPage on screen, the off note when the lyrics are tapped off, or nothing.
static void RenderLyric(void) {
    UIWindow* window = NFBKeyWindow();
    UIImageView* logo = window ? HeaderLogoInWindow(window) : nil;
    UIView* host = [window viewWithTag:kLyricHostTag];
    CGRect room = LyricRoom(window, logo);
    if (gLyricSlot < 0 || !gLyricPage || CGRectIsEmpty(room)) {
        if (host) {
            host.tag = 0;
            [gLyricFollow stop];
            [UIView animateWithDuration:0.3
                animations:^{
                    host.alpha = 0;
                }
                completion:^(BOOL finished) {
                    [host removeFromSuperview];
                }];
        }
        return;
    }
    if (host && (fabs(CGRectGetWidth(host.bounds) - CGRectGetWidth(room)) > 2 ||
                 fabs(CGRectGetMinX(host.frame) - CGRectGetMinX(room)) > 2)) {
        // The left side changed (the unified pair came or went): start over in the new room.
        host.tag = 0;
        [gLyricFollow stop];
        [host removeFromSuperview];
        host = nil;
    }
    if (!host) {
        host = [[UIView alloc] initWithFrame:room];
        host.tag = kLyricHostTag;
        UIView* stage = [[UIView alloc] initWithFrame:host.bounds];
        stage.tag = kLyricStageTag;
        stage.clipsToBounds = YES;
        stage.userInteractionEnabled = NO;
        [host addSubview:stage];
        [window addSubview:host];
        if (!gLyricFollow) {
            gLyricFollow = [NFBLyricFollow new];
        }
        [host addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:gLyricFollow
                                                                           action:@selector(tapped:)]];
        [gLyricFollow attachHost:host logo:logo];
    }
    UIView* stage = [host viewWithTag:kLyricStageTag];
    UIView* line = [stage viewWithTag:kLyricLineTag];
    UIView* off = [stage viewWithTag:kLyricOffTag];
    if (LyricsHidden()) {
        if (!off) {
            SwapLyricViews(stage, line, MakeLyricOffView(stage.bounds.size));
        }
        return;
    }
    if ([line isKindOfClass:[NFBLyricLineView class]] && ((NFBLyricLineView*)line).slot == gLyricSlot &&
        ((NFBLyricLineView*)line).page == gLyricPage) {
        return;
    }
    NFBLyricLineView* view = MakeLyricLineView(gLyricPage, gLyricSlot, stage.bounds.size);
    SwapLyricViews(stage, line ?: off, view);
    UpdateLyricFill(host);
}

// The pages of line `index` (or of the pause after it), cut for `room` points.
static NSArray<BHTLyricPage*>* LyricPagesFor(NSInteger index, BOOL pause, CGFloat room) {
    if (fabs(room - gLyricPagesRoom) > 0.5 || !gLyricPages) {
        gLyricPages = [NSMutableDictionary dictionary];
        gLyricPagesRoom = room;
    }
    NSNumber* key = @(index * 2 + (pause ? 1 : 0));
    NSArray<BHTLyricPage*>* pages = gLyricPages[key];
    if (pages) {
        return pages;
    }
    BHTLyricLine* line = gLyricLines[index];
    BHTLyricLine* next = index + 1 < (NSInteger)gLyricLines.count ? gLyricLines[index + 1] : nil;
    BHTLyricLine* shown = line;
    NSTimeInterval until;
    if (pause || line.text.length == 0) {
        // A pause (or an empty LRC line) shows notes that fill until the next line.
        shown = [BHTLyricLine new];
        shown.text = @"♪ ♪ ♪";
        shown.start = pause && line.end > 0 ? line.end : line.start;
        until = next ? next.start : shown.start + 5;
    } else if (line.end > line.start) {
        until = line.end;
    } else {
        until = line.start + MAX(0.4, MIN(((next ? next.start : line.start + 5) - line.start) * 0.9, 8.0));
    }
    pages = [BHTLyricText pagesForLine:shown until:until room:room];
    gLyricPages[key] = pages;
    return pages;
}

static void ShowLyricSlot(NSInteger slot, BHTLyricPage* page) {
    if (slot == gLyricSlot && (slot < 0 || page == gLyricPage)) {
        // The top bar can be rebuilt (a tab switch, the logo leaving and coming back).
        if (slot >= 0 && ![NFBKeyWindow() viewWithTag:kLyricHostTag]) {
            RenderLyric();
        }
        return;
    }
    gLyricSlot = slot;
    gLyricPage = slot >= 0 ? page : nil;
    RenderLyric();
}

static NSString* LyricsDebugLine(void) {
    return [NSString stringWithFormat:@"lyrics=%d hidden=%d %@ slot=%ld page=%@", [BHTSettings boolForKey:@"kemo_bubble_lyrics"],
                                      LyricsHidden(), gLyricLog, (long)gLyricSlot, gLyricPage.text.string ?: @"-"];
}

// Called with every Spotify answer (title nil when nothing is playing).
static void LyricsTrackUpdate(NSString* title, NSString* artist) {
    if (!LyricsEnabled()) {
        return;
    }
    BHTSpotify* spotify = [BHTSpotify shared];
    NSString* key = title.length ? [NSString stringWithFormat:@"%@|%@|%@", spotify.lastTrackID ?: @"", title, artist ?: @""]
                                 : nil;
    if (key && [key isEqualToString:gLyricKey]) {
        return;
    }
    gLyricKey = key;
    gLyricLines = nil;
    gLyricPages = nil;
    NSUInteger generation = ++gLyricGeneration;
    ShowLyricSlot(-1, nil);
    if (!key) {
        gLyricLog = @"nothing playing";
        return;
    }
    gLyricLog = [NSString stringWithFormat:@"looking up %@", key];
    [BHTLyrics fetchForTrackID:spotify.lastTrackID
                          isrc:spotify.lastISRC
                         title:title
                        artist:artist
                         album:spotify.lastAlbum
                      duration:spotify.lastDuration
                    completion:^(NSArray<BHTLyricLine*>* lines, NSString* note) {
                        if (generation != gLyricGeneration) {
                            return;
                        }
                        gLyricLines = lines;
                        gLyricPages = nil;
                        gLyricLog = [NSString stringWithFormat:@"%@: %@", key, note];
                        if (!lines && [note containsString:@"error"]) {
                            gLyricKey = nil; // a network failure: asked again with the next check
                        }
                    }];
}

// Ten times a second: which line, pause and page is being sung right now.
static void LyricsStep(void) {
    BHTSpotify* spotify = [BHTSpotify shared];
    BOOL active = [UIApplication sharedApplication].applicationState == UIApplicationStateActive;
    NSUInteger count = gLyricLines.count;
    if (!LyricsEnabled() || !active || count == 0 || !spotify.lastIsPlaying || !spotify.lastAnswerAt ||
        -[spotify.lastAnswerAt timeIntervalSinceNow] > 60) {
        ShowLyricSlot(-1, nil);
        return;
    }
    NSTimeInterval at = LyricsClock();
    if (spotify.lastDuration > 0 && at > spotify.lastDuration + 1) {
        ShowLyricSlot(-1, nil); // past the end: the next check will name the next song
        return;
    }
    // The last line that has started (binary search over the start times).
    NSInteger low = 0, high = (NSInteger)count - 1, index = -1;
    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        if (gLyricLines[mid].start <= at) {
            index = mid;
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }
    if (index < 0) {
        ShowLyricSlot(-1, nil); // before the first line
        return;
    }
    BHTLyricLine* line = gLyricLines[index];
    BHTLyricLine* next = index + 1 < (NSInteger)count ? gLyricLines[index + 1] : nil;
    BOOL pause = NO;
    if (line.end > line.start && at > line.end + 0.3) {
        if (!next) {
            ShowLyricSlot(-1, nil); // the last line is over
            return;
        }
        pause = next.start - line.end >= kLyricBreak;
    }
    UIWindow* window = NFBKeyWindow();
    CGRect room = LyricRoom(window, window ? HeaderLogoInWindow(window) : nil);
    if (CGRectIsEmpty(room)) {
        ShowLyricSlot(-1, nil);
        return;
    }
    NSArray<BHTLyricPage*>* pages = LyricPagesFor(index, pause, CGRectGetWidth(room));
    if (pages.count == 0) {
        ShowLyricSlot(-1, nil);
        return;
    }
    NSUInteger page = 0;
    while (page + 1 < pages.count && pages[page + 1].start <= at) {
        page++;
    }
    ShowLyricSlot((index * 2 + (pause ? 1 : 0)) * 32 + (NSInteger)MIN(page, 31), pages[page]);
}

// MARK: Spotify

static NSString* gLastTrack;
static NSDate* gSpotifyAt;

static void CheckSpotify(void) {
    NSInteger interval = MAX([BHTSettings integerForKey:@"kemo_bubble_spotify_interval"], 5);
    BOOL notices = [BHTSettings boolForKey:@"kemo_bubble_spotify"];
    if (LyricsEnabled()) {
        // The lyrics need the song change and the position soon, so they ask every 5 seconds.
        interval = 5;
    } else if (!notices) {
        return;
    }
    if (![BHTSpotify shared].isConnected) {
        gSpotifyLog = @"not connected (no login)";
        return;
    }
    if (gSpotifyAt && -[gSpotifyAt timeIntervalSinceNow] < interval) {
        return;
    }
    UIWindow* window = NFBKeyWindow();
    if (!window || !HeaderLogoInWindow(window)) {
        gSpotifyLog = @"waiting: the home logo is not on screen";
        return;
    }
    gSpotifyAt = [NSDate date];
    [[BHTSpotify shared]
        fetchCurrentlyPlaying:^(NSString* title, NSString* artist, NSString* shareURL, NSError* error) {
            NSString* when = [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                            dateStyle:NSDateFormatterNoStyle
                                                            timeStyle:NSDateFormatterMediumStyle];
            if (error) {
                gSpotifyLog = [NSString stringWithFormat:@"%@ error: %@", when, error.localizedDescription];
                // Too many requests: wait as long as Spotify says before asking again.
                NSNumber* retry = error.userInfo[@"retryAfter"];
                if (error.code == 429) {
                    gSpotifyAt = [NSDate dateWithTimeIntervalSinceNow:MAX(retry.doubleValue, 30) - interval];
                }
                return;
            }
            NFBClickerMusicUpdate(title, artist);
            LyricsTrackUpdate(title, artist);
            if (title.length == 0) {
                // Nothing is playing. The next song after this counts as a change.
                gLastTrack = @"";
                gSpotifyLog = [NSString stringWithFormat:@"%@ nothing playing", when];
                return;
            }
            NSString* track = [NSString stringWithFormat:@"%@|%@", title, artist ?: @""];
            BOOL changed = gLastTrack && ![gLastTrack isEqualToString:track];
            gSpotifyLog = [NSString stringWithFormat:@"%@ playing: %@ (%@)", when, track,
                                                     changed ? @"changed, showing" : @"same or first"];
            gLastTrack = track;
            // The clicker character says it (with notes) when it is on screen.
            if (changed && notices) {
                NFBClickerSay(title, YES);
            }
        }];
}

static void ApplyLogoShift(UIView* control);

// MARK: Tick

static NSUInteger gTicks;

// Twice a second: the cheap checks every time, the heavier ones every few seconds.
static void Tick(void) {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        return;
    }
    UIWindow* window = NFBKeyWindow();
    if (!window) {
        return;
    }
    gTicks++;
    NFBRecentTick();
    UIImageView* headerLogo = HeaderLogoInWindow(window);
    if (headerLogo) {
        ApplyLogoShift(headerLogo.superview.superview);
    }
    CheckSpotify();
    if (gTicks % 8 == 0) {
        CheckDDay();
    }
}

// MARK: Logo at the right end

// The logo is drawn a little larger than it is laid out, to sit with the 44pt profile
// button on the left.
static const CGFloat kLogoSize = 40.0;

// X 12.48 draws its own top bar on every screen, so there only the home logo
// (marked by HeaderLogoLoading.x) is moved, never another screen's title.
static BOOL IsXOwnTitleView(UIView* view) {
    static Class titleViewClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titleViewClass = NSClassFromString(@"_TtC11XNavigation22NavigationBarTitleView");
    });
    return titleViewClass && [view isKindOfClass:titleViewClass];
}

static void ApplyLogoShift(UIView* control) {
    UIWindow* window = control.window;
    UIView* parent = control.superview;
    if (!window || !parent) {
        return;
    }

    BOOL ownBar = IsXOwnTitleView(control);
    UIImageView* logo = nil;
    for (UIView* sub in control.subviews) {
        NSMutableArray<UIView*>* stack = [NSMutableArray arrayWithObject:sub];
        while (stack.count > 0 && !logo) {
            UIView* view = stack.lastObject;
            [stack removeLastObject];
            if ([view isKindOfClass:[UIImageView class]] && CGRectGetWidth(view.bounds) >= 24 &&
                CGRectGetWidth(view.bounds) <= 80 && ((UIImageView*)view).image &&
                (!ownBar || NFBIsHomeLogo(view))) {
                logo = (UIImageView*)view;
            }
            [stack addObjectsFromArray:view.subviews];
        }
    }
    if (!logo) {
        // X's own bar can hand the same title view to another screen's title.
        if (ownBar && !CATransform3DIsIdentity(control.layer.sublayerTransform)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            control.layer.sublayerTransform = CATransform3DIdentity;
            [CATransaction commit];
        }
        return;
    }

    // Why a layer transform on the children and not a view transform on the control: UIKit
    // sets the title's frame again on every layout, and for a view with a transform that
    // moves its centre to cancel the transform. The shift was cancelled, the next pass added
    // it again, and the logo ran off the screen. A sublayer transform is not part of the
    // frame, so UIKit never sees it and never cancels it.
    if (!CGAffineTransformIsIdentity(control.transform)) {
        [UIView performWithoutAnimation:^{
            control.transform = CGAffineTransformIdentity;
        }];
    }
    if (!CGAffineTransformIsIdentity(logo.transform)) {
        [UIView performWithoutAnimation:^{
            logo.transform = CGAffineTransformIdentity;
        }];
    }

    BOOL enabled = LogoAtRight();
    CATransform3D current = control.layer.sublayerTransform;
    if (!enabled) {
        if (!CATransform3DIsIdentity(current)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            control.layer.sublayerTransform = CATransform3DIdentity;
            [CATransaction commit];
        }
        return;
    }

    // Measured inside the navigation bar, not the window: while the side drawer slides
    // the whole screen sideways, but the bar's own coordinates stay put.
    // In X's own bar (12.48) the bar is XNavigation's NavigationBarView.
    static Class ownBarClass;
    static dispatch_once_t ownBarOnce;
    dispatch_once(&ownBarOnce, ^{
        ownBarClass = NSClassFromString(@"_TtC11XNavigation17NavigationBarView");
    });
    UIView* reference = parent;
    while (reference && ![reference isKindOfClass:[UINavigationBar class]] &&
           !(ownBarClass && [reference isKindOfClass:ownBarClass])) {
        reference = reference.superview;
    }
    reference = reference ?: window;
    // Where the logo should be: its centre mirrors the centre of the 44pt profile button
    // that sits 20pt from the left edge.
    CGFloat target = CGRectGetWidth(reference.bounds) - kEdgeMargin - 22;
    CGPoint middle = CGPointMake(CGRectGetMidX(logo.bounds), CGRectGetMidY(logo.bounds));

    // While UIKit is animating the title (it slides the title around when a refresh
    // starts) the logo is not chased: it is hidden if it is out flying, left alone if it
    // is near, and put in its place once the animation has ended.
    BOOL animating = NO;
    for (UIView* view = control; view && view != reference; view = view.superview) {
        if (view.layer.animationKeys.count > 0) {
            animating = YES;
            break;
        }
    }
    if (animating) {
        CALayer* shown = logo.layer.presentationLayer ?: logo.layer;
        CALayer* base = reference.layer.presentationLayer ?: reference.layer;
        CGPoint at = [shown convertPoint:middle toLayer:base];
        BOOL flying = fabs(at.x - target) > 40 || at.x < 0 || at.x > CGRectGetWidth(reference.bounds);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        control.layer.opacity = flying ? 0 : 1;
        [CATransaction commit];
        __weak UIView* weakControl = control;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           if (weakControl) {
                               ApplyLogoShift(weakControl);
                           }
                       });
        return;
    }

    // At rest: the shift is corrected by the remaining gap, so it does not matter how UIKit
    // has placed or sized the title. The size is the wanted 40pt over however big it is laid
    // out (about the control's centre, where the logo sits).
    CGPoint logoCenter = [reference convertPoint:middle fromView:logo];
    CGFloat gap = target - logoCenter.x;
    CGFloat tx = current.m41;
    CGFloat newTx = fabs(gap) > 0.5 ? tx + gap : tx;
    CGFloat scale = kLogoSize / MAX(CGRectGetWidth(logo.bounds), 1);
    gLogoShiftDebug = [NSString stringWithFormat:@"ref=%@ refWidth=%.0f logoX=%.1f target=%.1f gap=%.1f tx=%.1f scale=%.2f logo=%.1f control=%@",
                                                 NSStringFromClass(reference.class),
                                                 CGRectGetWidth(reference.bounds), logoCenter.x, target, gap,
                                                 newTx, scale, CGRectGetWidth(logo.bounds),
                                                 NSStringFromCGRect(control.frame)];
    if (control.layer.opacity < 1) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        control.layer.opacity = 1;
        [CATransaction commit];
    }
    if (fabs(newTx - tx) > 0.5 || fabs(scale - current.m11) > 0.01) {
        CATransform3D wanted = CATransform3DScale(CATransform3DMakeTranslation(newTx, 0, 0), scale, scale, 1);
        [CATransaction begin];
        if (fabs(gap) < 30 && fabs(scale - current.m11) < 0.01) {
            // A small correction (a few points, like the drawer opening and closing) eases in.
            [CATransaction setAnimationDuration:0.18];
        } else {
            [CATransaction setDisableActions:YES];
        }
        control.layer.sublayerTransform = wanted;
        [CATransaction commit];
    }
}

%hook _UINavigationBarTitleControl

- (void)layoutSubviews {
    %orig;
    ApplyLogoShift((UIView*)self);
}

- (void)setCenter:(CGPoint)center {
    %orig;
    ApplyLogoShift((UIView*)self);
}

- (void)setFrame:(CGRect)frame {
    %orig;
    ApplyLogoShift((UIView*)self);
}

- (void)didMoveToWindow {
    %orig;
    ApplyLogoShift((UIView*)self);
}

%end

// X 12.48's own bar: the title view that holds the home logo.
%hook _TtC11XNavigation22NavigationBarTitleView

- (void)layoutSubviews {
    %orig;
    ApplyLogoShift((UIView*)self);
}

- (void)setCenter:(CGPoint)center {
    %orig;
    ApplyLogoShift((UIView*)self);
}

- (void)setFrame:(CGRect)frame {
    %orig;
    ApplyLogoShift((UIView*)self);
}

- (void)didMoveToWindow {
    %orig;
    ApplyLogoShift((UIView*)self);
}

%end

// Ten times a second, but only while the lyrics are switched on. The half-second
// timer below starts it again after they are; the last step takes the line away.
static void RunLyricTimer(void) {
    static NSTimer* timer;
    if (timer || !LyricsEnabled()) {
        return;
    }
    timer = [NSTimer scheduledTimerWithTimeInterval:0.1
                                            repeats:YES
                                              block:^(NSTimer* t) {
                                                  LyricsStep();
                                                  if (!LyricsEnabled()) {
                                                      [t invalidate];
                                                      timer = nil;
                                                  }
                                              }];
}

%ctor {
    %init;
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification* note) {
                    static NSTimer* timer;
                    if (!timer) {
                        timer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                                repeats:YES
                                                                  block:^(NSTimer* t) {
                                                                      Tick();
                                                                      RunLyricTimer();
                                                                  }];
                    }
                    RunLyricTimer();
                }];
}
