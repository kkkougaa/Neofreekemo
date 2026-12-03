//
//  KemoFilterListViewController.h
//  NeoFreeBird
//

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, KemoFilterListKind) {
    KemoFilterListKindKeywords = 0,
    KemoFilterListKindPatterns,
    KemoFilterListKindUsers
};

// Add and remove one of the custom timeline filter's lists (timelines
// settings), in the shape of KemoKeywordListViewController.
@interface KemoFilterListViewController : UITableViewController

- (instancetype)initWithKind:(KemoFilterListKind)kind;

@end
