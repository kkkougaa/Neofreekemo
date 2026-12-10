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

static NSString* ExactSearchText(NSString* text) {
    if (![text isKindOfClass:[NSString class]]) return nil;
    NSString* trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;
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
