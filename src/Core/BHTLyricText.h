//
//  BHTLyricText.h
//  NeoFreeBird
//

#import <UIKit/UIKit.h>
#import "Core/BHTLyrics.h"

// How a lyric line is put on screen in the top bar: furigana over kanji, and a line too
// wide for the space cut into pages, each shown in turn like the next line, instead of
// being shrunk until it is unreadable.

// One screenful of a line.
@interface BHTLyricPage : NSObject
// The font, no colour (the view draws it in its own colour).
@property (nonatomic, copy) NSAttributedString* text;
// {range, reading} for the kanji on this page; the view draws them itself at one height.
@property (nonatomic, copy) NSArray<NSDictionary*>* furigana;
// When the page comes up: the line's start for the first page, else its first word's.
@property (nonatomic, assign) NSTimeInterval start;
// The words on this page with their times, and where each sits in `text`.
@property (nonatomic, copy) NSArray<BHTLyricWord*>* words;
@property (nonatomic, copy) NSArray<NSValue*>* ranges;
@end

@interface BHTLyricText : NSObject

// The pages of a line, `room` points wide. A line without word times gets them spread
// evenly by letters between its start and `until` (its end, or a little before the next
// line). Text is drawn at 15pt, at worst 14pt; a single word wider than the room is
// shrunk to fit on its own page.
+ (NSArray<BHTLyricPage*>*)pagesForLine:(BHTLyricLine*)line
                                  until:(NSTimeInterval)until
                                   room:(CGFloat)room;

// Readings for the kanji in `text` as {range, hiragana} pairs, from iOS's own Japanese
// analysis (it can miss a reading a song chooses on purpose).
+ (NSArray<NSDictionary*>*)furiganaForText:(NSString*)text;

@end

// Draws a page in one colour, furigana included. Every page puts its baseline at the same
// height, and every furigana at the same height above it, whatever font iOS falls back to
// for a glyph. `alpha` is applied after the colour is resolved for the light or dark look
// (a dynamic colour can drop an alpha given to it beforehand).
@interface BHTLyricTextView : UIView
- (instancetype)initWithPage:(BHTLyricPage*)page
                       color:(UIColor*)color
                       alpha:(CGFloat)alpha
                      height:(CGFloat)height;
// Width of the drawn text.
@property (nonatomic, readonly) CGFloat textWidth;
// Where character `index` of the page's text starts, in points from the left.
- (CGFloat)offsetForIndex:(NSUInteger)index;
@end
