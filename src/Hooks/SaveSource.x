//
//  SaveSource.x
//  NeoFreeBird
//

#import <ImageIO/ImageIO.h>
#import <Photos/Photos.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HookHelpers.h"

@interface TUISavePhotoDataProvider : NSObject
@end

@interface TUISavePhotoImageProvider : NSObject
@end

// MARK: - The tweet's address in a saved photo's metadata
// When a photo is saved from X (long press > save), the address of the tweet it
// came from (https://x.com/i/status/<id>) is written into the photo's own
// metadata: TIFF ImageDescription, IPTC Caption and Source, Exif UserComment.
// The pixels are not touched: the metadata is copied onto X's own data.
//
// Which tweet: X's savers (TUISavePhotoDataProvider -initWithData:fileExtension:,
// TUISavePhotoImageProvider -initWithImage:fileType:, 12.48 dump) only hold the
// picture, so the tweet is the one whose media was touched last (a touch in a
// status view's attachment area, statusID from its viewModel). A touch on a
// tweet outside its media, on an avatar or on the tab bar forgets it, and it
// is forgotten after 15 minutes, so a picture from somewhere else is never
// given an address that is not its own.

static NSString* const kSaveSourceKey = @"kemo_save_source";
static const CFAbsoluteTime kSourceLife = 15 * 60;
static const CFAbsoluteTime kPendingLife = 10;

static long long gSourceID;
static CFAbsoluteTime gSourceAt;
static NSString* gPendingURL;  // set by the image saver, used by the Photos call after it
static CFAbsoluteTime gPendingAt;
static NSInteger gTaggedData, gTaggedImage, gTaggedFile, gNoSource, gNotWritten;
static NSString* gLastSave = @"-";
static NSString* gLastTouch = @"-";

static BOOL SaveSourceOn(void) {
    return [BHTSettings boolForKey:kSaveSourceKey];
}

static NSString* Clock(void) {
    static NSDateFormatter* formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"HH:mm:ss";
    }
    return [formatter stringFromDate:[NSDate date]];
}

static id SSGetter(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return nil;
    }
}

static long long SSStatusID(id object) {
    SEL selector = @selector(statusID);
    if (!object || ![object respondsToSelector:selector]) return 0;
    NSMethodSignature* signature = [object methodSignatureForSelector:selector];
    const char* type = signature.methodReturnType;
    if (!type || (type[0] != 'q' && type[0] != 'Q' && type[0] != 'l' && type[0] != 'L')) return 0;
    @try {
        return ((long long (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return 0;
    }
}

// The tweet a status view shows; for a repost, the tweet that was reposted.
static long long StatusIDOfView(UIView* view) {
    id model = SSGetter(view, @"viewModel");
    if (!model) return 0;
    for (NSString* name in @[ @"representedStatus", @"status" ]) {
        long long statusID = SSStatusID(SSGetter(model, name));
        if (statusID > 0) return statusID;
    }
    return SSStatusID(model);
}

static NSString* SourceURL(void) {
    if (gSourceID <= 0 || CFAbsoluteTimeGetCurrent() - gSourceAt > kSourceLife) return nil;
    return [NSString stringWithFormat:@"https://x.com/i/status/%lld", gSourceID];
}

static void Forget(NSString* why) {
    if (gSourceID <= 0) return;
    gSourceID = 0;
    gLastTouch = [NSString stringWithFormat:@"%@ forgotten (%@)", Clock(), why];
}

// Called for every touch that begins: remembers the tweet whose media it is on.
static void NoteTouch(UIView* touched) {
    BOOL inMedia = NO;
    NSInteger depth = 0;
    for (UIView* view = touched; view && depth < 40; view = view.superview, depth++) {
        NSString* name = NSStringFromClass(view.class);
        if ([name hasPrefix:@"XNavigation.TabBar"] || [name isEqualToString:@"TUIAvatarImageView"] ||
            [name isEqualToString:@"TFNAvatarHeaderView"]) {
            Forget(name);
            return;
        }
        if ([name containsString:@"AttachmentContainerView"] || [name containsString:@"PhotoVideoForward"] ||
            [name containsString:@"MultiMediaView"]) {
            inMedia = YES;
            continue;
        }
        if ([name containsString:@"StatusView"] && [view respondsToSelector:NSSelectorFromString(@"viewModel")]) {
            long long statusID = StatusIDOfView(view);
            if (statusID <= 0) continue;
            if (inMedia) {
                gSourceID = statusID;
                gSourceAt = CFAbsoluteTimeGetCurrent();
                gLastTouch = [NSString stringWithFormat:@"%@ media of %lld (%@)", Clock(), statusID, name];
            } else {
                Forget(@"a tweet touched outside its media");
            }
            return;
        }
    }
}

static void Put(CGMutableImageMetadataRef metadata, CFStringRef dictionary, CFStringRef key, NSString* value) {
    CGImageMetadataSetValueMatchingImageProperty(metadata, dictionary, key, (__bridge CFTypeRef)value);
}

// `data` with the address written into its metadata; nil when it cannot be.
static NSData* TaggedData(NSData* data, NSString* url, NSString** why) {
    if (![data isKindOfClass:[NSData class]] || data.length == 0 || url.length == 0) {
        if (why) *why = @"no data";
        return nil;
    }
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) {
        if (why) *why = @"not a picture";
        return nil;
    }
    NSData* result = nil;
    CFStringRef type = CGImageSourceGetType(source);
    NSArray* writable = CFBridgingRelease(CGImageDestinationCopyTypeIdentifiers());
    NSString* typeName = (__bridge NSString*)type;
    if (!type || ![writable containsObject:typeName] || [typeName isEqualToString:@"com.compuserve.gif"] ||
        CGImageSourceGetCount(source) != 1) {
        if (why) *why = [NSString stringWithFormat:@"kind %@ left as it is", typeName ?: @"?"];
        CFRelease(source);
        return nil;
    }
    CGMutableImageMetadataRef metadata = CGImageMetadataCreateMutable();
    Put(metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFImageDescription, url);
    Put(metadata, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCaptionAbstract, url);
    Put(metadata, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCSource, url);
    Put(metadata, kCGImagePropertyExifDictionary, kCGImagePropertyExifUserComment, url);

    // Lossless: the compressed picture is copied, only the metadata changes.
    NSMutableData* output = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)output, type, 1, NULL);
    if (destination) {
        NSDictionary* options = @{
            (__bridge id)kCGImageDestinationMetadata : (__bridge id)metadata,
            (__bridge id)kCGImageDestinationMergeMetadata : @YES,
        };
        if (CGImageDestinationCopyImageSource(destination, source, (__bridge CFDictionaryRef)options, NULL)) result = output;
        CFRelease(destination);
    }
    if (!result) {
        // Written again at the best quality, with the source's own properties.
        NSMutableData* again = [NSMutableData data];
        CGImageDestinationRef second = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)again, type, 1, NULL);
        if (second) {
            NSMutableDictionary* properties =
                [(NSDictionary*)CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL)) mutableCopy]
                    ?: [NSMutableDictionary dictionary];
            NSArray* pairs = @[
                @[ (__bridge id)kCGImagePropertyTIFFDictionary, (__bridge id)kCGImagePropertyTIFFImageDescription ],
                @[ (__bridge id)kCGImagePropertyIPTCDictionary, (__bridge id)kCGImagePropertyIPTCCaptionAbstract ],
                @[ (__bridge id)kCGImagePropertyIPTCDictionary, (__bridge id)kCGImagePropertyIPTCSource ],
                @[ (__bridge id)kCGImagePropertyExifDictionary, (__bridge id)kCGImagePropertyExifUserComment ],
            ];
            for (NSArray* pair in pairs) {
                NSMutableDictionary* inner = [properties[pair[0]] mutableCopy] ?: [NSMutableDictionary dictionary];
                inner[pair[1]] = url;
                properties[pair[0]] = inner;
            }
            properties[(__bridge id)kCGImageDestinationLossyCompressionQuality] = @1.0;
            CGImageDestinationAddImageFromSource(second, source, 0, (__bridge CFDictionaryRef)properties);
            if (CGImageDestinationFinalize(second)) result = again;
            CFRelease(second);
        }
        if (!result && why) *why = [NSString stringWithFormat:@"could not write %@", typeName];
    }
    CFRelease(metadata);
    CFRelease(source);
    return result;
}

static void NoteSave(NSString* path, NSString* url, NSString* why) {
    gLastSave = url ? [NSString stringWithFormat:@"%@ %@: %@", Clock(), path, url]
                    : [NSString stringWithFormat:@"%@ %@: nothing written (%@)", Clock(), path, why ?: @"?"];
}

static NSString* TakePending(void) {
    NSString* url = gPendingURL;
    gPendingURL = nil;
    if (!url || CFAbsoluteTimeGetCurrent() - gPendingAt > kPendingLife) return nil;
    return url;
}

NSString* NFBSaveSourceDebugText(void) {
    NSString* url = SourceURL();
    return [NSString stringWithFormat:
                         @"on=%d | tweet now: %@ | last touch: %@%c"
                         @"written: X's data %ld, X's picture %ld, file %ld | no tweet known %ld, not written %ld%c"
                         @"last save: %@",
                         SaveSourceOn(), url ?: @"-", gLastTouch, 10, (long)gTaggedData, (long)gTaggedImage,
                         (long)gTaggedFile, (long)gNoSource, (long)gNotWritten, 10, gLastSave];
}

%hook UIWindow

- (void)sendEvent:(UIEvent*)event {
    if (event.type == UIEventTypeTouches && SaveSourceOn()) {
        for (UITouch* touch in event.allTouches) {
            if (touch.phase == UITouchPhaseBegan && touch.view) {
                NoteTouch(touch.view);
                break;
            }
        }
    }
    %orig;
}

%end

// X hands its saver the picture's own file data: the address goes into it.
%hook TUISavePhotoDataProvider

- (void)getPhotoFileData:(id)completion {
    if (SaveSourceOn()) {
        NSString* url = SourceURL();
        if (!url) {
            gNoSource++;
            NoteSave(@"X's data", nil, @"no tweet touched just before");
        } else {
            Ivar ivar = class_getInstanceVariable(object_getClass(self), "_data");
            NSData* data = ivar ? object_getIvar(self, ivar) : nil;
            NSString* why = nil;
            NSData* tagged = TaggedData(data, url, &why);
            BOOL stored = NO;
            if (tagged) {
                @try {
                    [(NSObject*)self setValue:tagged forKey:@"data"];  // KVC reaches _data and keeps it retained
                    stored = YES;
                } @catch (__unused NSException* exception) {
                }
            }
            if (stored) {
                gTaggedData++;
                NoteSave(@"X's data", url, nil);
            } else {
                gNotWritten++;
                NoteSave(@"X's data", nil, !ivar ? @"no _data" : tagged ? @"could not put it back" : why);
            }
        }
    }
    %orig;
}

%end

// X hands its saver a decoded picture: the Photos call that follows gets it.
%hook TUISavePhotoImageProvider

- (void)getPhotoImage:(id)completion {
    if (SaveSourceOn()) {
        NSString* url = SourceURL();
        if (url) {
            gPendingURL = url;
            gPendingAt = CFAbsoluteTimeGetCurrent();
        } else {
            gNoSource++;
            NoteSave(@"X's picture", nil, @"no tweet touched just before");
        }
    }
    %orig;
}

%end

%hook PHAssetChangeRequest

+ (id)creationRequestForAssetFromImage:(UIImage*)image {
    NSString* url = SaveSourceOn() ? TakePending() : nil;
    if (url && image) {
        NSData* encoded = UIImageJPEGRepresentation(image, 0.95);
        NSString* why = nil;
        NSData* tagged = TaggedData(encoded, url, &why);
        if (tagged) {
            PHAssetCreationRequest* request = [PHAssetCreationRequest creationRequestForAsset];
            [request addResourceWithType:PHAssetResourceTypePhoto data:tagged options:nil];
            gTaggedImage++;
            NoteSave(@"X's picture", url, nil);
            return (id)request;
        }
        gNotWritten++;
        NoteSave(@"X's picture", nil, why);
    }
    return %orig;
}

+ (id)creationRequestForAssetFromImageAtFileURL:(NSURL*)fileURL {
    NSString* url = SaveSourceOn() ? TakePending() : nil;
    if (url && fileURL.isFileURL) {
        NSString* why = nil;
        NSData* tagged = TaggedData([NSData dataWithContentsOfURL:fileURL], url, &why);
        if (tagged) {
            PHAssetCreationRequest* request = [PHAssetCreationRequest creationRequestForAsset];
            [request addResourceWithType:PHAssetResourceTypePhoto data:tagged options:nil];
            gTaggedFile++;
            NoteSave(@"file", url, nil);
            return (id)request;
        }
        gNotWritten++;
        NoteSave(@"file", nil, why);
    }
    return %orig;
}

%end

%hook PHAssetCreationRequest

- (void)addResourceWithType:(PHAssetResourceType)type data:(NSData*)data options:(PHAssetResourceCreationOptions*)options {
    NSString* url = (type == PHAssetResourceTypePhoto && SaveSourceOn()) ? TakePending() : nil;
    if (url) {
        NSString* why = nil;
        NSData* tagged = TaggedData(data, url, &why);
        if (tagged) {
            gTaggedImage++;
            NoteSave(@"X's picture", url, nil);
            %orig(type, tagged, options);
            return;
        }
        gNotWritten++;
        NoteSave(@"X's picture", nil, why);
    }
    %orig;
}

- (void)addResourceWithType:(PHAssetResourceType)type fileURL:(NSURL*)fileURL options:(PHAssetResourceCreationOptions*)options {
    NSString* url = (type == PHAssetResourceTypePhoto && SaveSourceOn()) ? TakePending() : nil;
    if (url && fileURL.isFileURL) {
        NSString* why = nil;
        NSData* tagged = TaggedData([NSData dataWithContentsOfURL:fileURL], url, &why);
        if (tagged) {
            gTaggedFile++;
            NoteSave(@"file", url, nil);
            [self addResourceWithType:type data:tagged options:options];
            return;
        }
        gNotWritten++;
        NoteSave(@"file", nil, why);
    }
    %orig;
}

%end
