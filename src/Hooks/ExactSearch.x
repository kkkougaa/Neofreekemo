// 7.3.204: searches typed into X's search bar always go out as an exact
// phrase: the text is put in double quotes before X reads it.
//
// What it stands on, read from the 12.48 XAppLibraries dump:
// - TwitterSearchV2.SearchBar (_TtC15TwitterSearchV29SearchBar) is the text
//   field's delegate; -textFieldShouldReturn: (B24@0:8@16) is the search key.
// - -[SearchBar textFieldEditingChanged] (v16@0:8) is how the bar learns what
//   the field holds (setting the text in code does not send that event), so
//   it is called after the text is changed.
//
// Left as typed: empty text, text that already has a double quote (the user
// wrote their own phrase, or it was quoted before), and text with a search
// operator (from:, lang:, min_faves:, -filter: …), which quotes would break.

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

//
// 7.3.215 (the user wanted it switchable): Settings > Search > "kemo_exact_search"
// turns it off (on unless set). And one search can skip it with a leading "!":
// "!고양이 사진" goes out as 고양이 사진, unquoted, with the "!" taken off.
static NSString* ExactSearchText(NSString* text) {
    if (![text isKindOfClass:[NSString class]]) return nil;
    NSString* trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;
    if ([trimmed hasPrefix:@"!"] || [trimmed hasPrefix:@"！"]) {
        NSString* plain = [[trimmed substringFromIndex:1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return plain.length ? plain : nil;
    }
    id on = [[NSUserDefaults standardUserDefaults] objectForKey:@"kemo_exact_search"];
    if (on && ![on boolValue]) return nil;
    // Straight and curly double quotes: the user's own phrase.
    if ([trimmed rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\"“”"]].location != NSNotFound) return nil;
    static NSRegularExpression* operatorPattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        operatorPattern = [NSRegularExpression regularExpressionWithPattern:@"(^|\\s)-?[A-Za-z_]+:\\S" options:0 error:nil];
    });
    if ([operatorPattern firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)]) return nil;
    return [NSString stringWithFormat:@"\"%@\"", trimmed];
}

%hook _TtC15TwitterSearchV29SearchBar

- (BOOL)textFieldShouldReturn:(UITextField*)textField {
    @try {
        NSString* quoted = [textField isKindOfClass:[UITextField class]] ? ExactSearchText(textField.text) : nil;
        if (quoted) {
            textField.text = quoted;
            SEL changed = NSSelectorFromString(@"textFieldEditingChanged");
            id bar = (id)self;
            if ([bar respondsToSelector:changed]) ((void (*)(id, SEL))objc_msgSend)(bar, changed);
        }
    } @catch (NSException* exception) {
        NSLog(@"[BHT] exact search: %@", exception.name);
    }
    return %orig;
}

%end
