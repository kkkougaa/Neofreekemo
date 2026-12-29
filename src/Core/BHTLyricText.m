//
//  BHTLyricText.m
//  NeoFreeBird
//

#import "Core/BHTLyricText.h"
#import <CoreText/CoreText.h>

static const CGFloat kFontSize = 15.0;
static const CGFloat kSmallestFontSize = 14.0; // "not shrunk too much": below this the line is cut
static const CGFloat kLoneWordMinSize = 13.0; // the user wants no tiny text

@implementation BHTLyricPage
@end

#pragma mark - Characters

static BOOL IsKanji(unichar c) {
    return (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0xF900 && c <= 0xFAFF) ||
           c == 0x3005; // 々
}

static BOOL IsKana(unichar c) {
    return (c >= 0x3041 && c <= 0x309F) || (c >= 0x30A1 && c <= 0x30FA) || c == 0x30FC;
}

static BOOL HasKanji(NSString* text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        if (IsKanji([text characterAtIndex:i])) {
            return YES;
        }
    }
    return NO;
}

static BOOL HasJapanese(NSString* text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (IsKanji(c) || IsKana(c)) {
            return YES;
        }
    }
    return NO;
}

// Katakana to hiragana, so okurigana compare equal whichever script they are in.
static unichar Hiragana(unichar c) {
    return (c >= 0x30A1 && c <= 0x30F6) ? c - 0x60 : c;
}

static CFStringTokenizerRef CreateTokenizer(NSString* text) {
    // Kept in a variable of its own: a bare CFLocaleRef would not keep the locale
    // alive until the call in an optimized build.
    NSLocale* locale = [NSLocale localeWithLocaleIdentifier:HasJapanese(text) ? @"ja" : @"en"];
    return CFStringTokenizerCreate(NULL, (__bridge CFStringRef)text, CFRangeMake(0, text.length),
                                   kCFStringTokenizerUnitWordBoundary, (__bridge CFLocaleRef)locale);
}

#pragma mark - Layout

@implementation BHTLyricText

+ (NSArray<NSDictionary*>*)furiganaForText:(NSString*)text {
    if (!HasKanji(text)) {
        return @[];
    }
    NSMutableArray<NSDictionary*>* found = [NSMutableArray array];
    CFStringTokenizerRef tokenizer = CreateTokenizer(text);
    if (!tokenizer) {
        return @[];
    }
    while (CFStringTokenizerAdvanceToNextToken(tokenizer) != kCFStringTokenizerTokenNone) {
        CFRange r = CFStringTokenizerGetCurrentTokenRange(tokenizer);
        NSString* surface = [text substringWithRange:NSMakeRange(r.location, r.length)];
        if (!HasKanji(surface)) {
            continue;
        }
        NSString* latin = CFBridgingRelease(
            CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription));
        if (![latin isKindOfClass:[NSString class]] || latin.length == 0) {
            continue;
        }
        NSMutableString* kana = [latin mutableCopy];
        CFStringTransform((__bridge CFMutableStringRef)kana, NULL, kCFStringTransformLatinHiragana, false);
        // A reading that did not turn wholly into kana is not shown.
        BOOL clean = kana.length > 0;
        for (NSUInteger i = 0; i < kana.length && clean; i++) {
            clean = IsKana([kana characterAtIndex:i]);
        }
        if (!clean) {
            continue;
        }
        // Okurigana are written in kana already: "光る" reads "ひかる", the ruby goes on "光" as "ひか".
        NSUInteger head = 0, tailS = surface.length, tailK = kana.length;
        while (tailS > head && tailK > 0 && IsKana([surface characterAtIndex:tailS - 1]) &&
               Hiragana([surface characterAtIndex:tailS - 1]) == [kana characterAtIndex:tailK - 1]) {
            tailS--;
            tailK--;
        }
        NSUInteger headK = 0;
        while (head < tailS && headK < tailK && IsKana([surface characterAtIndex:head]) &&
               Hiragana([surface characterAtIndex:head]) == [kana characterAtIndex:headK]) {
            head++;
            headK++;
        }
        if (tailS <= head || tailK <= headK) {
            continue;
        }
        NSString* core = [surface substringWithRange:NSMakeRange(head, tailS - head)];
        if (!HasKanji(core)) {
            continue;
        }
        [found addObject:@{
            @"range" : [NSValue valueWithRange:NSMakeRange(r.location + head, tailS - head)],
            @"reading" : [kana substringWithRange:NSMakeRange(headK, tailK - headK)],
        }];
    }
    CFRelease(tokenizer);
    return found;
}

// A line without word times: words are its space-separated parts, or for Japanese and
// Chinese the tokenizer's words, timed evenly by letters across the line.
static NSArray<BHTLyricWord*>* SpreadWords(NSString* text, NSTimeInterval from, NSTimeInterval to) {
    NSMutableArray<NSString*>* parts = [NSMutableArray array];
    NSMutableArray<NSNumber*>* joined = [NSMutableArray array];
    if ([text rangeOfString:@" "].location != NSNotFound || !HasJapanese(text)) {
        for (NSString* part in [text componentsSeparatedByString:@" "]) {
            if (part.length) {
                [parts addObject:part];
                [joined addObject:@NO];
            }
        }
    } else {
        CFStringTokenizerRef tokenizer = CreateTokenizer(text);
        NSUInteger at = 0;
        while (tokenizer && CFStringTokenizerAdvanceToNextToken(tokenizer) != kCFStringTokenizerTokenNone) {
            CFRange r = CFStringTokenizerGetCurrentTokenRange(tokenizer);
            NSUInteger end = r.location + r.length;
            if (end <= at) {
                continue;
            }
            // What lies between tokens (punctuation) rides with the token after it.
            [parts addObject:[text substringWithRange:NSMakeRange(at, end - at)]];
            [joined addObject:@(parts.count > 1)];
            at = end;
        }
        if (tokenizer) {
            CFRelease(tokenizer);
        }
        if (at < text.length) {
            if (parts.count) {
                parts[parts.count - 1] = [parts.lastObject stringByAppendingString:[text substringFromIndex:at]];
            } else {
                [parts addObject:text];
                [joined addObject:@NO];
            }
        }
    }
    NSUInteger letters = 0;
    for (NSString* part in parts) {
        letters += part.length;
    }
    NSTimeInterval span = MAX(to - from, 0.3);
    NSMutableArray<BHTLyricWord*>* words = [NSMutableArray array];
    NSTimeInterval t = from;
    for (NSUInteger i = 0; i < parts.count; i++) {
        BHTLyricWord* word = [BHTLyricWord new];
        word.text = parts[i];
        word.joined = [joined[i] boolValue];
        word.start = t;
        t += span * parts[i].length / MAX(letters, 1);
        word.end = t;
        [words addObject:word];
    }
    return words;
}

// Furigana are not Core Text ruby: ruby sits on top of each glyph's own font, and iOS draws
// kanji and kana from different fallback fonts, so the readings came out at different
// heights. The view draws them itself at one height instead.
static NSAttributedString* Styled(NSString* text, NSArray<NSDictionary*>* furigana, CGFloat size) {
    UIFont* font = [UIFont systemFontOfSize:size weight:UIFontWeightBold];
    return [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName : font}];
}

static CGFloat Width(NSAttributedString* text) {
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGFloat width = line ? CTLineGetTypographicBounds(line, NULL, NULL, NULL) : 0;
    if (line) {
        CFRelease(line);
    }
    return width;
}

// The furigana that fall wholly inside `range`, moved to start at its start.
static NSArray<NSDictionary*>* FuriganaWithin(NSArray<NSDictionary*>* furigana, NSRange range) {
    NSMutableArray* out = [NSMutableArray array];
    for (NSDictionary* ruby in furigana) {
        NSRange r = [ruby[@"range"] rangeValue];
        if (r.location >= range.location && NSMaxRange(r) <= NSMaxRange(range)) {
            [out addObject:@{
                @"range" : [NSValue valueWithRange:NSMakeRange(r.location - range.location, r.length)],
                @"reading" : ruby[@"reading"],
            }];
        }
    }
    return out;
}

+ (NSArray<BHTLyricPage*>*)pagesForLine:(BHTLyricLine*)line
                                  until:(NSTimeInterval)until
                                   room:(CGFloat)room {
    NSArray<BHTLyricWord*>* words = line.words.count ? line.words : SpreadWords(line.text ?: @"", line.start, until);
    if (words.count == 0) {
        return @[];
    }
    // The line put together from its words, so each word's place in it is known.
    NSMutableString* text = [NSMutableString string];
    NSMutableArray<NSValue*>* ranges = [NSMutableArray array];
    for (BHTLyricWord* word in words) {
        if (text.length && !word.joined) {
            [text appendString:@" "];
        }
        [ranges addObject:[NSValue valueWithRange:NSMakeRange(text.length, word.text.length)]];
        [text appendString:word.text];
    }
    NSArray<NSDictionary*>* furigana = [self furiganaForText:text];

    // Where a page may end: after a word, unless that would cut a furigana in two.
    NSMutableArray<NSNumber*>* breaks = [NSMutableArray array]; // index of the last word of each unit
    for (NSUInteger k = 0; k < words.count; k++) {
        NSUInteger cut = NSMaxRange(ranges[k].rangeValue);
        BOOL inside = NO;
        for (NSDictionary* ruby in furigana) {
            NSRange r = [ruby[@"range"] rangeValue];
            if (cut > r.location && cut < NSMaxRange(r)) {
                inside = YES;
            }
        }
        if (!inside || k + 1 == words.count) {
            [breaks addObject:@(k)];
        }
    }

    // A line a little too wide shrinks to at most 14pt; one wider than that is cut into
    // pages at the full size.
    CGFloat size = kFontSize;
    while (size > kSmallestFontSize && Width(Styled(text, furigana, size)) > room) {
        size -= 0.5;
    }
    if (Width(Styled(text, furigana, size)) > room) {
        size = kFontSize;
    }

    NSMutableArray<BHTLyricPage*>* pages = [NSMutableArray array];
    NSUInteger first = 0; // first word of the page being filled
    NSUInteger b = 0;
    while (first < words.count) {
        // Take units while they fit.
        NSUInteger last = NSNotFound;
        while (b < breaks.count) {
            NSUInteger candidate = breaks[b].unsignedIntegerValue;
            NSUInteger from = ranges[first].rangeValue.location;
            NSRange span = NSMakeRange(from, NSMaxRange(ranges[candidate].rangeValue) - from);
            CGFloat width = Width(Styled([text substringWithRange:span], FuriganaWithin(furigana, span), size));
            if (width > room && last != NSNotFound) {
                break;
            }
            last = candidate;
            b++;
            if (width > room) {
                break; // one unit wider than the room: it goes alone, shrunk below
            }
        }
        if (last == NSNotFound) {
            break;
        }
        NSUInteger from = ranges[first].rangeValue.location;
        NSRange span = NSMakeRange(from, NSMaxRange(ranges[last].rangeValue) - from);
        NSString* pageText = [text substringWithRange:span];
        NSArray* pageFurigana = FuriganaWithin(furigana, span);
        CGFloat pageSize = size;
        while (pageSize > kLoneWordMinSize && Width(Styled(pageText, pageFurigana, pageSize)) > room) {
            pageSize -= 0.5;
        }
        BHTLyricPage* page = [BHTLyricPage new];
        page.text = Styled(pageText, pageFurigana, pageSize);
        page.furigana = pageFurigana;
        page.start = pages.count == 0 ? line.start : words[first].start;
        page.words = [words subarrayWithRange:NSMakeRange(first, last - first + 1)];
        NSMutableArray<NSValue*>* pageRanges = [NSMutableArray array];
        for (NSUInteger k = first; k <= last; k++) {
            NSRange r = ranges[k].rangeValue;
            [pageRanges addObject:[NSValue valueWithRange:NSMakeRange(r.location - from, r.length)]];
        }
        page.ranges = pageRanges;
        [pages addObject:page];
        first = last + 1;
    }
    return pages;
}

@end

#pragma mark - Drawing

@implementation BHTLyricTextView {
    BHTLyricPage* _page;
    CTLineRef _line;
    UIColor* _color;
    CGFloat _alpha;
}

- (instancetype)initWithPage:(BHTLyricPage*)page
                       color:(UIColor*)color
                       alpha:(CGFloat)alpha
                      height:(CGFloat)height {
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)page.text);
    CGFloat width = line ? ceil(CTLineGetTypographicBounds(line, NULL, NULL, NULL)) : 0;
    self = [super initWithFrame:CGRectMake(0, 0, width + 4, height)];
    if (self) {
        _page = page;
        _line = line;
        _textWidth = width;
        _color = color;
        _alpha = alpha;
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    } else if (line) {
        CFRelease(line);
    }
    return self;
}

- (void)dealloc {
    if (_line) {
        CFRelease(_line);
    }
}

- (CGFloat)offsetForIndex:(NSUInteger)index {
    return _line ? CTLineGetOffsetForStringIndex(_line, (CFIndex)index, NULL) : 0;
}

- (void)traitCollectionDidChange:(UITraitCollection*)previous {
    [super traitCollectionDidChange:previous];
    [self setNeedsDisplay]; // a dynamic colour resolves anew in light and dark
}

// The same text with an explicit colour on every character.
static CTLineRef ColoredLine(NSAttributedString* text, CGColorRef color) {
    NSMutableAttributedString* colored = [text mutableCopy];
    [colored addAttribute:(__bridge NSString*)kCTForegroundColorAttributeName
                    value:(__bridge id)color
                    range:NSMakeRange(0, colored.length)];
    return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)colored);
}

- (void)drawRect:(CGRect)rect {
    if (!_line || _page.text.length == 0) {
        return;
    }
    UITraitCollection* traits = self.window.traitCollection ?: self.traitCollection;
    UIColor* resolved = [[_color resolvedColorWithTraitCollection:traits] colorWithAlphaComponent:_alpha];
    CGFloat height = CGRectGetHeight(self.bounds);

    // One baseline for every page: the 15pt line centred a little below the middle, which
    // leaves the room above for furigana.
    UIFont* font = [UIFont systemFontOfSize:kFontSize weight:UIFontWeightBold];
    CGFloat center = height / 2 + 3;
    CGFloat baselineDown = center + (font.ascender + font.descender) / 2;

    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    CGContextTranslateCTM(context, 0, height);
    CGContextScaleCTM(context, 1, -1);

    CTLineRef line = ColoredLine(_page.text, resolved.CGColor);
    if (line) {
        CGContextSetTextPosition(context, 0, height - baselineDown);
        CTLineDraw(line, context);
        CFRelease(line);
    }

    // Furigana: centred over their kanji, all on one baseline just above the tallest glyph.
    UIFont* rubyFont = [UIFont systemFontOfSize:kFontSize * 0.5 weight:UIFontWeightSemibold];
    CGFloat rubyBaselineDown = baselineDown - kFontSize * 0.98 - 1.5;
    for (NSDictionary* ruby in _page.furigana) {
        NSRange range = [ruby[@"range"] rangeValue];
        if (NSMaxRange(range) > _page.text.length) {
            continue;
        }
        CGFloat x0 = [self offsetForIndex:range.location];
        CGFloat x1 = [self offsetForIndex:NSMaxRange(range)];
        NSAttributedString* reading = [[NSAttributedString alloc]
            initWithString:ruby[@"reading"]
                attributes:@{NSFontAttributeName : rubyFont}];
        CTLineRef rubyLine = ColoredLine(reading, resolved.CGColor);
        if (!rubyLine) {
            continue;
        }
        CGFloat width = CTLineGetTypographicBounds(rubyLine, NULL, NULL, NULL);
        // A reading wider than its kanji may hang over a little; beyond that it is narrowed.
        CGFloat room = (x1 - x0) + kFontSize * 0.5;
        CGFloat squeeze = width > room ? room / width : 1;
        CGFloat start = (x0 + x1) / 2 - width * squeeze / 2;
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, start, height - rubyBaselineDown);
        CGContextScaleCTM(context, squeeze, 1);
        CGContextSetTextPosition(context, 0, 0);
        CTLineDraw(rubyLine, context);
        CGContextRestoreGState(context);
        CFRelease(rubyLine);
    }
    CGContextRestoreGState(context);
}

@end
