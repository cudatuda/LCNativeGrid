#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <fcntl.h>
#import <unistd.h>
#import <math.h>

// Host-only launcher. Native LiveContainer owns actual launch/auth.
static NSString *const NGPrefPortraitColumns = @"LCNativeGrid.portraitColumns";
static NSString *const NGPrefLandscapeColumns = @"LCNativeGrid.landscapeColumns";
static NSString *const NGPrefIconScale = @"LCNativeGrid.iconScale";
static NSString *const NGPrefSpacing = @"LCNativeGrid.spacing";
static NSString *const NGPrefShowNames = @"LCNativeGrid.showNames";
static NSString *const NGPrefLabelLines = @"LCNativeGrid.labelLines";
static NSString *const NGPrefShowBadges = @"LCNativeGrid.showBadges";
static NSString *const NGPrefGrouped = @"LCNativeGrid.grouped";
static NSString *const NGPrefSortMode = @"LCNativeGrid.sortMode";
static NSString *const NGPrefDefaultView = @"LCNativeGrid.defaultView";
static NSString *const NGPrefHaptics = @"LCNativeGrid.haptics";
static NSString *const NGNavItemID = @"LCNativeGrid.menu";
static char NGGridKey, NGPendingKey;
static NSString *const NGVersion = @"0.4.0";
static NSInteger const NGNavItemTag = 0x4E47;
@class NGGrid;
static __weak NGGrid *NGCurrentGrid;
static BOOL NGInstallingNav;
static BOOL gUpdatingBarItems;

static id NGGet(id obj, NSString *name) {
    SEL s = NSSelectorFromString(name);
    return [obj respondsToSelector:s] ? ((id(*)(id,SEL))objc_msgSend)(obj,s) : nil;
}
static BOOL NGHost(void) {
    Class c = NSUserDefaults.class;
    SEL s = NSSelectorFromString(@"isLiveProcess");
    if (![c respondsToSelector:s] || ![c respondsToSelector:NSSelectorFromString(@"lcGuestAppId")]) return NO;
    if (((BOOL(*)(id,SEL))objc_msgSend)(c,s) || NGGet(c,@"lcGuestAppId")) return NO;
    NSBundle *b = NGGet(c,@"lcMainBundle");
    NSString *v = b.infoDictionary[@"CFBundleShortVersionString"];
    return [v isKindOfClass:NSString.class] && [v compare:@"3.8.0" options:NSNumericSearch] != NSOrderedAscending && NSClassFromString(@"LCUtils") != Nil;
}
static BOOL NGFlag(id value) {
    return value != nil && (![value respondsToSelector:@selector(boolValue)] || [value boolValue]);
}
static NSString *NGNonempty(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}
static NSUserDefaults *NGPrefs(void) { return NSUserDefaults.standardUserDefaults; }
static void NGRegisterDefaults(void) {
    [NGPrefs() registerDefaults:@{
        NGPrefPortraitColumns: @4,
        NGPrefLandscapeColumns: @0,
        NGPrefIconScale: @1,
        NGPrefSpacing: @1,
        NGPrefShowNames: @YES,
        NGPrefLabelLines: @2,
        NGPrefShowBadges: @YES,
        NGPrefGrouped: @NO,
        NGPrefSortMode: @"sync",
        NGPrefDefaultView: @"grid",
        NGPrefHaptics: @YES
    }];
}
static void NGResetDefaults(void) {
    for (NSString *key in @[NGPrefPortraitColumns, NGPrefLandscapeColumns, NGPrefIconScale, NGPrefSpacing, NGPrefShowNames, NGPrefLabelLines, NGPrefShowBadges, NGPrefGrouped, NGPrefSortMode, NGPrefDefaultView, NGPrefHaptics, @"LCNativeGrid.columns"]) {
        [NGPrefs() removeObjectForKey:key];
    }
    NGRegisterDefaults();
}
static void NGHaptic(UIImpactFeedbackStyle style) {
    if (![NGPrefs() boolForKey:NGPrefHaptics]) return;
    UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:style];
    [gen impactOccurred];
}

// LiveContainer stores sort keys in the app-group suite. The Swift LCUtils
// accessor is not exported to Objective-C, so open the suite via LCSharedUtils.
static NSUserDefaults *NGAppGroupDefaults(void) {
    NSString *suite = NGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupID");
    if ([suite isKindOfClass:NSString.class] && suite.length && ![suite isEqualToString:@"Unknown"]) {
        NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:suite];
        if (prefs) return prefs;
    }
    return NSUserDefaults.standardUserDefaults;
}

static NSDictionary *NGMeta(NSURL *url) {
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"LCAppInfo.plist"]];
    return [meta isKindOfClass:NSDictionary.class] ? meta : @{};
}
static NSDictionary *NGVisibleInfo(NSURL *url) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"Info.plist"]];
    if (![info isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *meta = NGMeta(url);
    if (NGFlag(info[@"isHidden"]) || NGFlag(meta[@"isHidden"])) return nil;
    return info;
}
static NSString *NGResolvedBundleId(NSDictionary *info, NSDictionary *meta) {
    if (NGFlag(meta[@"doUseLCBundleId"])) {
        NSString *original = NGNonempty(meta[@"LCOrignalBundleIdentifier"]);
        if (original) return original;
    }
    return NGNonempty(info[@"LCBundleIdentifier"]) ?: NGNonempty(info[@"CFBundleIdentifier"]) ?: @"";
}
static BOOL NGContainerRunning(NSString *folder) {
    if (!folder.length) return NO;
    Class cls = NSClassFromString(@"LCSharedUtils");
    SEL s = NSSelectorFromString(@"getContainerUsingLCSchemeWithFolderName:");
    if (![cls respondsToSelector:s]) return NO;
    id scheme = ((id(*)(id,SEL,id))objc_msgSend)(cls, s, folder);
    return [scheme isKindOfClass:NSString.class] && [scheme length] > 0;
}

@interface NGContainer : NSObject
@property(nonatomic,copy) NSString *folderName;
@property(nonatomic,copy) NSString *name;
@end
@implementation NGContainer
@end

@interface NGEntry : NSObject
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,copy) NSString *name;
@property(nonatomic,copy) NSString *folder;
@property(nonatomic,copy) NSString *bundleId;
@property(nonatomic,copy) NSString *containerFolder;
@property(nonatomic,strong) NSArray<NGContainer *> *containers;
@property(nonatomic,strong) NSDate *lastLaunched;
@property(nonatomic,strong) NSDate *installationDate;
@property(nonatomic) BOOL locked;
@property(nonatomic) BOOL shared;
@property(nonatomic) BOOL running;
@end
@implementation NGEntry
@end

static NSArray<NSURL *> *NGRoots(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *roots = [NSMutableArray new];
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if (docs) [roots addObject:[docs URLByAppendingPathComponent:@"Applications"]];
    NSURL *group = NGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupPath");
    if ([group isKindOfClass:NSURL.class]) [roots addObject:[group URLByAppendingPathComponent:@"LiveContainer/Applications"]];
    return roots;
}

static NSArray<NSString *> *NGNativeIdentity(NSURL *url) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"Info.plist"]];
    if (![info isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *meta = NGMeta(url);
    NSString *name = NGNonempty(info[@"CFBundleDisplayName"]) ?: NGNonempty(info[@"CFBundleName"]) ?: NGNonempty(info[@"CFBundleExecutable"]);
    NSString *version = NGNonempty(info[@"CFBundleShortVersionString"]) ?: NGNonempty(info[@"CFBundleVersion"]) ?: @"Unknown";
    NSString *bundle = NGResolvedBundleId(info, meta);
    if (!name || !bundle.length) return nil;
    return @[name,[NSString stringWithFormat:@"%@ - %@",version,bundle]];
}
static NSArray<NSString *> *NGUniqueNativeIdentity(NGEntry *entry) {
    if (!NGVisibleInfo(entry.url)) return nil;
    NSArray *identity = NGNativeIdentity(entry.url);
    if (!identity) return nil;
    NSString *wanted = entry.url.URLByResolvingSymlinksInPath.path;
    NSMutableSet<NSString *> *seen = [NSMutableSet new];
    NSUInteger matches = 0;
    BOOL found = NO;
    for (NSURL *root in NGRoots()) {
        for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:0 error:NULL]) {
            if (![url.pathExtension isEqualToString:@"app"]) continue;
            NSString *path = url.URLByResolvingSymlinksInPath.path;
            if ([seen containsObject:path]) continue;
            [seen addObject:path];
            NSArray *candidate = NGNativeIdentity(url);
            if (!candidate || ![identity isEqualToArray:candidate]) continue;
            matches++;
            if ([path isEqualToString:wanted]) found = YES;
            if (matches > 1) return nil;
        }
    }
    return found && matches == 1 ? identity : nil;
}
static BOOL NGNativeLabelsMatch(UIView *root, NSArray<NSString *> *identity) {
    for (UIView *child in root.subviews) {
        if (![child isKindOfClass:UIStackView.class]) continue;
        UIStackView *details = (UIStackView *)child;
        NSArray<UIView *> *rows = details.arrangedSubviews;
        if (details.axis != UILayoutConstraintAxisVertical || rows.count < 2 ||
            ![rows[0] isKindOfClass:UIStackView.class] || ![rows[1] isKindOfClass:UILabel.class]) continue;
        UIStackView *header = (UIStackView *)rows[0];
        UIView *first = header.arrangedSubviews.firstObject;
        if (header.axis != UILayoutConstraintAxisHorizontal || ![first isKindOfClass:UILabel.class]) continue;
        if ([((UILabel *)first).text isEqualToString:identity[0]] &&
            [((UILabel *)rows[1]).text isEqualToString:identity[1]]) return YES;
    }
    return NO;
}
static UIControl *NGNativeRunControl(UIView *view, UIViewController *banner) {
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        NSArray<NSString *> *actions = [control actionsForTarget:banner forControlEvent:UIControlEventTouchUpInside];
        if ([actions containsObject:@"runButtonTapped"]) return control;
    }
    for (UIView *child in view.subviews) {
        UIControl *control = NGNativeRunControl(child,banner);
        if (control) return control;
    }
    return nil;
}
static Class NGBannerClass;
static UIViewController *NGFindNativeBanner(UIViewController *host, UIScrollView *scroll, NSArray<NSString *> *identity, NSUInteger *count) {
    if (!host || !scroll.window || !NGBannerClass) return nil;
    NSMutableArray<UIViewController *> *queue = [NSMutableArray arrayWithObject:host];
    UIViewController *found = nil;
    while (queue.count) {
        UIViewController *vc = queue.lastObject;
        [queue removeLastObject];
        if (![vc isKindOfClass:NGBannerClass]) {
            [queue addObjectsFromArray:vc.childViewControllers];
            continue;
        }
        UIView *v = vc.viewIfLoaded;
        if (!v.window || v.window != scroll.window || v.hidden || ![v isDescendantOfView:scroll]) continue;
        if (!NGNativeLabelsMatch(v,identity)) continue;
        (*count)++;
        if (*count > 1) return nil;
        found = vc;
    }
    return found;
}
static UIControl *NGFindNativeRun(UIViewController *host, UIScrollView *scroll, NSArray<NSString *> *identity, NSUInteger *count) {
    UIViewController *banner = NGFindNativeBanner(host, scroll, identity, count);
    return banner ? NGNativeRunControl(banner.viewIfLoaded, banner) : nil;
}

static NSArray<NGContainer *> *NGReadContainers(NSDictionary *meta) {
    NSMutableArray *out = [NSMutableArray new];
    id raw = meta[@"LCContainers"];
    if ([raw isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)raw) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSString *folder = NGNonempty(item[@"folderName"]);
            if (!folder) continue;
            NGContainer *c = [NGContainer new];
            c.folderName = folder;
            c.name = NGNonempty(item[@"name"]) ?: folder;
            [out addObject:c];
        }
    }
    if (!out.count) {
        NSString *uuid = NGNonempty(meta[@"LCDataUUID"]);
        if (uuid) {
            NGContainer *c = [NGContainer new];
            c.folderName = uuid; c.name = uuid;
            [out addObject:c];
        }
    }
    return out;
}

static NSString *NGEffectiveSort(void) {
    NSString *mode = [NGPrefs() stringForKey:NGPrefSortMode] ?: @"sync";
    if ([mode isEqualToString:@"sync"] || !mode.length) {
        return [NGAppGroupDefaults() stringForKey:@"LCAppSortType"] ?: @"default";
    }
    return mode;
}

static NSArray<NGEntry *> *NGReadEntriesFromRoots(NSArray<NSURL *> *roots) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableSet *paths = [NSMutableSet new];
    NSMutableArray *entries = [NSMutableArray new];
    NSUInteger rootIndex = 0;
    for (NSURL *root in roots) {
        BOOL sharedRoot = rootIndex++ > 0;
        NSArray *contents = [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL];
        for (NSURL *url in contents) {
            if (![url.pathExtension isEqualToString:@"app"]) continue;
            NSString *path = url.URLByResolvingSymlinksInPath.path;
            if ([paths containsObject:path]) continue;
            [paths addObject:path];
            NSDictionary *info = NGVisibleInfo(url);
            if (!info) continue;
            NSDictionary *meta = NGMeta(url);
            NGEntry *entry = [NGEntry new];
            entry.url = url;
            entry.folder = url.lastPathComponent;
            entry.shared = sharedRoot;
            id name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
            entry.name = [name isKindOfClass:NSString.class] ? name : entry.folder.stringByDeletingPathExtension;
            entry.locked = NGFlag(meta[@"isLocked"]) || NGFlag(info[@"isLocked"]);
            entry.bundleId = NGResolvedBundleId(info, meta);
            entry.containers = NGReadContainers(meta);
            entry.containerFolder = NGNonempty(meta[@"LCDataUUID"]) ?: entry.containers.firstObject.folderName;
            if ([meta[@"lastLaunched"] isKindOfClass:NSDate.class]) entry.lastLaunched = meta[@"lastLaunched"];
            if ([meta[@"installationDate"] isKindOfClass:NSDate.class]) entry.installationDate = meta[@"installationDate"];
            [entries addObject:entry];
        }
    }
    return entries;
}
static void NGAnnotateRunning(NSArray<NGEntry *> *entries) {
    for (NGEntry *entry in entries) entry.running = NGContainerRunning(entry.containerFolder);
}

static NSArray<NGEntry *> *NGSortEntries(NSArray<NGEntry *> *entries) {
    NSString *sort = NGEffectiveSort();
    NSArray *order = [NGAppGroupDefaults() arrayForKey:@"LCCustomSortOrder"] ?: @[];
    if ([sort isEqualToString:@"default"]) return entries;
    NSMutableArray *sorted = [entries mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(NGEntry *a, NGEntry *b) {
        if ([sort isEqualToString:@"custom"]) {
            NSUInteger ai = [order indexOfObject:[NSString stringWithFormat:@"%@:%@",a.bundleId,a.folder]];
            NSUInteger bi = [order indexOfObject:[NSString stringWithFormat:@"%@:%@",b.bundleId,b.folder]];
            BOOL aFound = ai != NSNotFound, bFound = bi != NSNotFound;
            if (aFound && bFound && ai != bi) return ai < bi ? NSOrderedAscending : NSOrderedDescending;
            if (aFound != bFound) return aFound ? NSOrderedAscending : NSOrderedDescending;
        }
        if ([sort isEqualToString:@"last_launched"] || [sort isEqualToString:@"installationDate"] || [sort isEqualToString:@"alphabetical"] || [sort isEqualToString:@"reverse_alphabetical"] || [sort isEqualToString:@"custom"]) {
            if ([sort isEqualToString:@"last_launched"] || [sort isEqualToString:@"installationDate"]) {
                NSDate *ad = [sort isEqualToString:@"last_launched"] ? a.lastLaunched : a.installationDate;
                NSDate *bd = [sort isEqualToString:@"last_launched"] ? b.lastLaunched : b.installationDate;
                if (ad && !bd) return NSOrderedAscending;
                if (!ad && bd) return NSOrderedDescending;
                if (ad && bd && [ad compare:bd] != NSOrderedSame) return [bd compare:ad];
            }
        }
        NSComparisonResult names = [sort isEqualToString:@"reverse_alphabetical"] ?
            [b.name localizedStandardCompare:a.name] : [a.name localizedStandardCompare:b.name];
        if (names != NSOrderedSame) return names;
        return [a.url.path localizedStandardCompare:b.url.path];
    }];
    return sorted;
}

static BOOL NGDarkIcon(void) {
    return [NGAppGroupDefaults() boolForKey:@"darkModeIcon"];
}
static NSString *NGIconCacheKey(NGEntry *entry) {
    return [NSString stringWithFormat:@"%@|%d", entry.url.path, NGDarkIcon()];
}
static UIImage *NGImageFromDisk(NSURL *url) {
    if (!url) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:NULL];
    if (!data.length) return nil;
    return [UIImage imageWithData:data];
}
static UIImage *NGIconFromDisk(NGEntry *entry, BOOL dark) {
    NSString *cachedName = dark ? @"LCAppIconDark.png" : @"LCAppIconLight.png";
    UIImage *cached = NGImageFromDisk([entry.url URLByAppendingPathComponent:cachedName]);
    if (cached) return cached;
    for (NSString *name in @[@"AppIcon60x60@3x.png", @"AppIcon60x60@2x.png", @"AppIcon76x76@2x~ipad.png"]) {
        UIImage *im = NGImageFromDisk([entry.url URLByAppendingPathComponent:name]);
        if (im) return im;
    }
    return nil;
}
static UIImage *NGIcon(NGEntry *entry) {
    if (![NSThread isMainThread]) return nil;
    BOOL dark = NGDarkIcon();
    UIImage *disk = NGIconFromDisk(entry, dark);
    if (disk) return disk;
    SEL s = NSSelectorFromString(@"generateIconForBundleURL:style:hasBorder:");
    if ([UIImage.class respondsToSelector:s]) {
        @try {
            UIImage *image = ((id(*)(id,SEL,id,NSInteger,BOOL))objc_msgSend)(UIImage.class,s,entry.url,dark ? 1 : 0,YES);
            if (image) return image;
        } @catch (NSException *exception) { (void)exception; }
    }
    return [UIImage systemImageNamed:@"app.fill"];
}

@interface NGSearchHeader : UICollectionReusableView
@end
@implementation NGSearchHeader
- (void)layoutSubviews {
    [super layoutSubviews];
    for (UIView *child in self.subviews) {
        if ([child isKindOfClass:UISearchBar.class]) child.frame = CGRectInset(self.bounds, 0, 2);
    }
}
@end

@interface NGHeader : UICollectionReusableView
@property(nonatomic,strong) UILabel *title;
@end
@implementation NGHeader
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _title = [UILabel new];
        _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        _title.adjustsFontForContentSizeCategory = YES;
        _title.textColor = UIColor.labelColor;
        [self addSubview:_title];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.title.frame = CGRectInset(self.bounds, 8, 0);
}
@end

@interface NGCell : UICollectionViewCell
@property(nonatomic,strong) UIImageView *icon;
@property(nonatomic,strong) UILabel *caption;
@property(nonatomic,strong) UILabel *badge;
@property(nonatomic,copy) NSString *representedPath;
@property(nonatomic) CGFloat iconSize;
@property(nonatomic) BOOL showName;
@property(nonatomic) NSInteger labelLines;
@end
@implementation NGCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _icon = [UIImageView new];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.clipsToBounds = YES;
        _icon.backgroundColor = UIColor.secondarySystemBackgroundColor;
        _icon.layer.cornerCurve = kCACornerCurveContinuous;
        _caption = [UILabel new];
        _caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        _caption.adjustsFontForContentSizeCategory = YES;
        _caption.textAlignment = NSTextAlignmentCenter;
        _caption.textColor = UIColor.labelColor;
        _caption.adjustsFontSizeToFitWidth = YES;
        _caption.minimumScaleFactor = 0.7;
        _caption.lineBreakMode = NSLineBreakByTruncatingTail;
        _badge = [UILabel new];
        _badge.font = [UIFont systemFontOfSize:9 weight:UIFontWeightSemibold];
        _badge.textAlignment = NSTextAlignmentCenter;
        _badge.textColor = UIColor.whiteColor;
        _badge.backgroundColor = UIColor.systemOrangeColor;
        _badge.clipsToBounds = YES;
        _badge.hidden = YES;
        [self.contentView addSubview:_icon];
        [self.contentView addSubview:_caption];
        [self.contentView addSubview:_badge];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;
        self.showName = YES;
        self.labelLines = 2;
    } return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutContents];
}
- (void)layoutForIcon:(CGFloat)iconSize showName:(BOOL)showName lines:(NSInteger)lines {
    self.iconSize = iconSize;
    self.showName = showName;
    self.labelLines = lines;
    [self layoutContents];
}
- (void)layoutContents {
    CGFloat iconSize = self.iconSize > 0 ? self.iconSize : 60;
    BOOL showName = self.showName;
    NSInteger lines = self.labelLines > 0 ? self.labelLines : 2;
    CGFloat w = self.bounds.size.width;
    CGFloat s = MIN(iconSize, MAX(36, w - 10));
    _icon.frame = CGRectMake((w-s)/2, 4, s, s);
    _icon.layer.cornerRadius = s * 0.2237;
    _icon.layer.cornerCurve = kCACornerCurveContinuous;
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    CGFloat captionH = showName ? MIN(40, MAX(16, ceil(font.lineHeight) * MAX(1, lines))) : 0;
    _caption.hidden = !showName;
    _caption.numberOfLines = MAX(1, lines);
    _caption.frame = CGRectMake(2, s + 8, MAX(0, w-4), captionH);
    _badge.layer.cornerRadius = 7;
    _badge.frame = CGRectMake(CGRectGetMaxX(_icon.frame) - 12, CGRectGetMinY(_icon.frame) - 2, 16, 14);
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.representedPath = nil;
    self.icon.image = nil;
    self.caption.text = nil;
    self.badge.hidden = YES;
}
- (void)setHighlighted:(BOOL)highlighted { [super setHighlighted:highlighted]; self.contentView.alpha = highlighted ? 0.55 : 1; }
@end

@class NGGrid;
@interface NGSettingsController : UITableViewController
@property(nonatomic,weak) NGGrid *grid;
@end

@interface NGGrid : UIViewController <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UISearchBarDelegate>
@property(nonatomic,strong) UICollectionView *grid;
@property(nonatomic,strong) UILabel *empty;
@property(nonatomic,strong) NSArray<NGEntry *> *all;
@property(nonatomic,strong) NSArray<NGEntry *> *shown;
@property(nonatomic,strong) NSArray<NSArray<NGEntry *> *> *sections;
@property(nonatomic,strong) NSArray<NSString *> *sectionTitles;
@property(nonatomic,strong) NSCache *icons;
@property(nonatomic,copy) NSString *query;
@property(nonatomic,weak) UIScrollView *nativeScroll;
@property(nonatomic,weak) UIViewController *host;
@property(nonatomic) BOOL nativeMode;
@property(nonatomic) BOOL reloadPending;
@property(nonatomic) BOOL launchPending;
@property(nonatomic) BOOL settingsSeek;
@property(nonatomic) NSUInteger launchGeneration;
@property(nonatomic) NSUInteger reloadGeneration;
@property(nonatomic) CGFloat originalAlpha;
@property(nonatomic) BOOL originalInteraction;
@property(nonatomic) BOOL originalAccessibilityHidden;
@property(nonatomic,strong) UITapGestureRecognizer *returnGesture;
@property(nonatomic,strong) NSMutableArray *watchers;
@property(nonatomic,strong) NSMutableSet<NSString *> *watchedPaths;
@property(nonatomic,copy) NSArray<NSString *> *displaySignature;
@property(nonatomic,strong) NSArray<NSLayoutConstraint *> *scrollConstraints;
@property(nonatomic,weak) UIScrollView *constrainedScroll;
@property(nonatomic,strong) UIView *launchOverlay;
@property(nonatomic,strong) UIActivityIndicatorView *launchSpinner;
@property(nonatomic) CGPoint savedNativeOffset;
@property(nonatomic) BOOL savedNativeOffsetValid;
@property(nonatomic) CGFloat keyboardOverlap;
@property(nonatomic,strong) UIRefreshControl *refresh;
@property(nonatomic,strong) UIBarButtonItem *menuButton;
@property(nonatomic,strong) UISearchBar *searchBar;
@property(nonatomic,strong) NSMutableArray<UIView *> *hiddenNativeSearchViews;
@property(nonatomic) BOOL didApplyInitialOffset;
@property(nonatomic) CGFloat appliedTopInset;
- (void)mountReplacing:(UIScrollView *)scroll;
- (void)requestReload;
- (void)showGrid;
- (void)showNative;
- (void)applySettings;
- (void)installNavButton;
@end

@implementation NGSettingsController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    if (![NSThread isMainThread]) {
        __weak NGSettingsController *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf viewDidLoad]; });
        return;
    }
    [super viewDidLoad];
    self.title = @"Grid Settings";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Reset" style:UIBarButtonItemStylePlain target:self action:@selector(resetDefaults)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
}
- (void)done {
    if (![NSThread isMainThread]) {
        __weak NGSettingsController *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf done]; });
        return;
    }
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)resetDefaults {
    if (![NSThread isMainThread]) {
        __weak NGSettingsController *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf resetDefaults]; });
        return;
    }
    NGResetDefaults();
    [self.tableView reloadData];
    [self.grid applySettings];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"Layout", @"Labels & Badges", @"Grouping & Sorting", @"Interaction"][section];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 4 : (section == 1 ? 3 : (section == 2 ? 3 : 1));
}
- (UIMenu *)choiceMenu:(NSArray<NSString *> *)options current:(NSInteger)current handler:(void(^)(NSInteger))handler {
    __weak NGSettingsController *weakSelf = self;
    NSMutableArray<UIAction *> *actions = [NSMutableArray new];
    for (NSInteger i = 0; i < (NSInteger)options.count; i++) {
        NSInteger index = i;
        UIAction *action = [UIAction actionWithTitle:options[i] image:nil identifier:nil handler:^(__kindof UIAction *a) {
            handler(index);
            [weakSelf.tableView reloadData];
            [weakSelf.grid applySettings];
        }];
        action.state = i == current ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    return [UIMenu menuWithTitle:@"" children:actions];
}
- (UITableViewCell *)choiceCell:(NSString *)title value:(NSString *)value menu:(UIMenu *)menu {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.detailTextLabel.text = value;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.title = value;
    config.image = [UIImage systemImageNamed:@"chevron.up.chevron.down"];
    config.imagePlacement = NSDirectionalRectEdgeTrailing;
    config.imagePadding = 4;
    config.baseForegroundColor = UIColor.secondaryLabelColor;
    config.contentInsets = NSDirectionalEdgeInsetsMake(4, 8, 4, 0);
    button.configuration = config;
    button.showsMenuAsPrimaryAction = YES;
    button.menu = menu;
    button.accessibilityLabel = title;
    button.accessibilityValue = value;
    [button sizeToFit];
    CGRect frame = button.bounds;
    frame.size.width = MAX(frame.size.width, 88);
    frame.size.height = MAX(frame.size.height, 32);
    button.bounds = frame;
    cell.accessoryView = button;
    UIButton *rowButton = [UIButton buttonWithType:UIButtonTypeCustom];
    rowButton.showsMenuAsPrimaryAction = YES;
    rowButton.menu = menu;
    rowButton.translatesAutoresizingMaskIntoConstraints = NO;
    rowButton.accessibilityElementsHidden = YES;
    [cell.contentView addSubview:rowButton];
    [NSLayoutConstraint activateConstraints:@[
        [rowButton.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
        [rowButton.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
        [rowButton.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [rowButton.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor]
    ]];
    return cell;
}
- (UITableViewCell *)toggleCell:(NSString *)title key:(NSString *)key {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    UISwitch *toggle = [UISwitch new];
    toggle.on = [NGPrefs() boolForKey:key];
    toggle.accessibilityIdentifier = key;
    [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}
- (NSString *)columnsLabel:(NSInteger)value { return value <= 0 ? @"Auto" : [NSString stringWithFormat:@"%ld", (long)value]; }
- (NSString *)scaleLabel:(NSInteger)value { return @[@"Compact", @"Normal", @"Large"][MAX(0, MIN(2, value))]; }
- (NSString *)spacingLabel:(NSInteger)value { return @[@"Compact", @"Normal", @"Spacious"][MAX(0, MIN(2, value))]; }
- (NSString *)sortLabel {
    NSString *mode = [NGPrefs() stringForKey:NGPrefSortMode] ?: @"sync";
    if ([mode isEqualToString:@"alphabetical"]) return @"Alphabetical";
    if ([mode isEqualToString:@"last_launched"]) return @"Recently Launched";
    if ([mode isEqualToString:@"custom"]) return @"Custom";
    return @"Sync with LiveContainer";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == 0) {
        if (path.row == 0) {
            NSInteger stored = [NGPrefs() integerForKey:NGPrefPortraitColumns];
            NSInteger current = stored <= 0 ? 0 : stored - 2;
            return [self choiceCell:@"Portrait Columns" value:[self columnsLabel:stored] menu:[self choiceMenu:@[@"Auto", @"3", @"4", @"5", @"6"] current:current handler:^(NSInteger i) {
                [NGPrefs() setInteger:i == 0 ? 0 : i + 2 forKey:NGPrefPortraitColumns];
            }]];
        }
        if (path.row == 1) {
            NSInteger stored = [NGPrefs() integerForKey:NGPrefLandscapeColumns];
            NSInteger current = stored <= 0 ? 0 : stored - 4;
            return [self choiceCell:@"Landscape / iPad Columns" value:[self columnsLabel:stored] menu:[self choiceMenu:@[@"Auto", @"5", @"6", @"7", @"8"] current:current handler:^(NSInteger i) {
                [NGPrefs() setInteger:i == 0 ? 0 : i + 4 forKey:NGPrefLandscapeColumns];
            }]];
        }
        if (path.row == 2) {
            NSInteger current = [NGPrefs() integerForKey:NGPrefIconScale];
            return [self choiceCell:@"Icon Size" value:[self scaleLabel:current] menu:[self choiceMenu:@[@"Compact", @"Normal", @"Large"] current:current handler:^(NSInteger i) {
                [NGPrefs() setInteger:i forKey:NGPrefIconScale];
            }]];
        }
        NSInteger current = [NGPrefs() integerForKey:NGPrefSpacing];
        return [self choiceCell:@"Grid Spacing" value:[self spacingLabel:current] menu:[self choiceMenu:@[@"Compact", @"Normal", @"Spacious"] current:current handler:^(NSInteger i) {
            [NGPrefs() setInteger:i forKey:NGPrefSpacing];
        }]];
    }
    if (path.section == 1) {
        if (path.row == 0) return [self toggleCell:@"Show App Names" key:NGPrefShowNames];
        if (path.row == 1) {
            NSInteger lines = MAX(1, [NGPrefs() integerForKey:NGPrefLabelLines]);
            return [self choiceCell:@"Label Lines" value:[NSString stringWithFormat:@"%ld", (long)lines] menu:[self choiceMenu:@[@"1 Line", @"2 Lines"] current:lines - 1 handler:^(NSInteger i) {
                [NGPrefs() setInteger:i + 1 forKey:NGPrefLabelLines];
            }]];
        }
        return [self toggleCell:@"Show Badges" key:NGPrefShowBadges];
    }
    if (path.section == 2) {
        if (path.row == 0) return [self toggleCell:@"Group Private / Shared" key:NGPrefGrouped];
        if (path.row == 1) {
            NSString *mode = [NGPrefs() stringForKey:NGPrefSortMode] ?: @"sync";
            NSInteger current = [mode isEqualToString:@"alphabetical"] ? 1 : ([mode isEqualToString:@"last_launched"] ? 2 : ([mode isEqualToString:@"custom"] ? 3 : 0));
            return [self choiceCell:@"Sort" value:[self sortLabel] menu:[self choiceMenu:@[@"Sync with LiveContainer", @"Alphabetical", @"Recently Launched", @"Custom"] current:current handler:^(NSInteger i) {
                [NGPrefs() setObject:@[@"sync", @"alphabetical", @"last_launched", @"custom"][i] forKey:NGPrefSortMode];
            }]];
        }
        BOOL list = [[NGPrefs() stringForKey:NGPrefDefaultView] isEqualToString:@"list"];
        return [self choiceCell:@"Default View" value:list ? @"Native List" : @"Grid" menu:[self choiceMenu:@[@"Grid", @"Native List"] current:list ? 1 : 0 handler:^(NSInteger i) {
            [NGPrefs() setObject:i == 1 ? @"list" : @"grid" forKey:NGPrefDefaultView];
        }]];
    }
    return [self toggleCell:@"Haptic Feedback" key:NGPrefHaptics];
}
- (void)toggleChanged:(UISwitch *)toggle {
    if (![NSThread isMainThread]) {
        __weak NGSettingsController *weakSelf = self;
        UISwitch *retained = toggle;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf toggleChanged:retained]; });
        return;
    }
    [NGPrefs() setBool:toggle.on forKey:toggle.accessibilityIdentifier];
    [self.grid applySettings];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    UIView *accessory = [tableView cellForRowAtIndexPath:path].accessoryView;
    if (![accessory isKindOfClass:UIButton.class]) return;
    UIButton *button = (UIButton *)accessory;
    SEL show = NSSelectorFromString(@"performPrimaryAction");
    if ([button respondsToSelector:show]) ((void(*)(id,SEL))objc_msgSend)(button, show);
}
@end

@implementation NGGrid
- (void)viewDidLoad {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf viewDidLoad]; });
        return;
    }
    [super viewDidLoad];
    NGRegisterDefaults();
    self.title = @"Apps";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.view.tintColor = UIColor.tintColor;
    self.icons = [NSCache new]; self.icons.countLimit = 240;
    self.query = @"";
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 0;
    self.grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    self.grid.backgroundColor = UIColor.systemBackgroundColor;
    self.grid.alwaysBounceVertical = YES;
    self.grid.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.grid.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.grid.dataSource = self; self.grid.delegate = self;
    [self.grid registerClass:NGCell.class forCellWithReuseIdentifier:@"app"];
    [self.grid registerClass:NGHeader.class forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"header"];
    [self.grid registerClass:NGSearchHeader.class forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"search"];
    self.searchBar = [UISearchBar new];
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.placeholder = @"Search";
    self.searchBar.delegate = self;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.hiddenNativeSearchViews = [NSMutableArray new];
    self.refresh = [UIRefreshControl new];
    [self.refresh addTarget:self action:@selector(pulledRefresh) forControlEvents:UIControlEventValueChanged];
    self.grid.refreshControl = self.refresh;
    self.empty = [UILabel new];
    self.empty.textColor = UIColor.secondaryLabelColor;
    self.empty.textAlignment = NSTextAlignmentCenter;
    self.empty.numberOfLines = 0;
    self.empty.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.empty.adjustsFontForContentSizeCategory = YES;
    self.empty.text = @"No matching apps\nTry a different search, or use the Apps menu for grid settings.";
    [self.view addSubview:self.grid];
    [self.view addSubview:self.empty];
    self.launchOverlay = [UIView new];
    self.launchOverlay.backgroundColor = [UIColor.systemBackgroundColor colorWithAlphaComponent:0.55];
    self.launchOverlay.hidden = YES;
    self.launchSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.launchSpinner.hidesWhenStopped = YES;
    self.launchSpinner.color = UIColor.labelColor;
    [self.launchOverlay addSubview:self.launchSpinner];
    [self.view addSubview:self.launchOverlay];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadNotification:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadNotification:) name:NSUserDefaultsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(nativeSearchChanged:) name:UITextFieldTextDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(contentSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    self.watchers = [NSMutableArray new];
    self.watchedPaths = [NSMutableSet new];
    [self attachWatchers];
    if ([[NGPrefs() stringForKey:NGPrefDefaultView] isEqualToString:@"list"]) self.nativeMode = YES;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (dispatch_source_t source in self.watchers) dispatch_source_cancel(source);
    for (UIView *view in self.hiddenNativeSearchViews) view.hidden = NO;
}
- (void)attachWatchers {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf attachWatchers]; });
        return;
    }
    for (NSURL *root in NGRoots()) {
        NSString *path = root.path;
        if (!path.length || [self.watchedPaths containsObject:path]) continue;
        int fd = open(root.fileSystemRepresentation, O_EVTONLY);
        if (fd < 0) continue;
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE, dispatch_get_main_queue());
        if (!source) { close(fd); continue; }
        [self.watchedPaths addObject:path];
        __weak NGGrid *weakSelf = self;
        dispatch_source_set_event_handler(source, ^{
            void (^handle)(void) = ^{
                NGGrid *grid = weakSelf;
                if (!grid) return;
                [grid.watchedPaths removeObject:path];
                [grid requestReload];
                [grid attachWatchers];
            };
            if (![NSThread isMainThread]) {
                dispatch_async(dispatch_get_main_queue(), handle);
                return;
            }
            handle();
        });
        dispatch_source_set_cancel_handler(source, ^{ close(fd); });
        [self.watchers addObject:source];
        dispatch_resume(source);
    }
}
- (BOOL)usesWideLayout {
    CGSize size = self.view.bounds.size;
    return size.width >= 700 || size.width > size.height;
}
- (NSInteger)columnCountForWidth:(CGFloat)width {
    NSInteger stored = [NGPrefs() integerForKey:[self usesWideLayout] ? NGPrefLandscapeColumns : NGPrefPortraitColumns];
    if (stored >= 3) return stored;
    // iPhone portrait Auto matches the Home Screen: 4 icons per row.
    if (![self usesWideLayout]) return 4;
    CGFloat minWidth = 84;
    NSInteger scale = [NGPrefs() integerForKey:NGPrefIconScale];
    if (scale == 0) minWidth -= 8;
    if (scale == 2) minWidth += 10;
    NSInteger cols = (NSInteger)floor(MAX(width, minWidth) / minWidth);
    if (cols < 5) cols = 5;
    if (cols > 10) cols = 10;
    return cols;
}
- (CGFloat)iconSizeForWidth:(CGFloat)width {
    NSInteger scale = [NGPrefs() integerForKey:NGPrefIconScale];
    CGFloat base = MIN(76, MAX(44, width - 12));
    if (scale == 0) return MAX(40, base * 0.86);
    if (scale == 2) return MIN(width - 8, base * 1.12);
    return base;
}
- (CGFloat)lineSpacing {
    NSInteger spacing = [NGPrefs() integerForKey:NGPrefSpacing];
    return spacing == 0 ? 6 : (spacing == 2 ? 18 : 12);
}
- (UIEdgeInsets)mirroredGridInsets {
    UIEdgeInsets safe = self.view.safeAreaInsets;
    UIEdgeInsets native = self.nativeScroll ? self.nativeScroll.adjustedContentInset : UIEdgeInsetsZero;
    // Use the real navigation-bar safe area. LiveContainer's native scroll inset
    // also includes large-title / searchable space and pushes the grid too far down.
    CGFloat top = safe.top;
    CGFloat bottom = MAX(safe.bottom, native.bottom) + self.keyboardOverlap;
    if (top < 1 && self.host.navigationController.navigationBar && !self.host.navigationController.navigationBarHidden) {
        CGRect bar = [self.view convertRect:self.host.navigationController.navigationBar.bounds fromView:self.host.navigationController.navigationBar];
        top = MAX(top, CGRectGetMaxY(bar));
    }
    return UIEdgeInsetsMake(MAX(0, top), 0, MAX(0, bottom), 0);
}
- (void)syncGridInsetsResetOffset:(BOOL)resetOffset {
    UIEdgeInsets inset = [self mirroredGridInsets];
    UIEdgeInsets current = self.grid.contentInset;
    BOOL insetChanged = fabs(current.top - inset.top) > 0.5 || fabs(current.bottom - inset.bottom) > 0.5;
    BOOL atTop = self.grid.contentOffset.y <= -self.appliedTopInset + 1.5;
    if (insetChanged) {
        self.grid.contentInset = inset;
        self.grid.scrollIndicatorInsets = inset;
        self.grid.verticalScrollIndicatorInsets = UIEdgeInsetsMake(inset.top, 0, inset.bottom, 0);
    }
    BOOL shouldReset = resetOffset || !self.didApplyInitialOffset || (insetChanged && atTop);
    if (shouldReset && !self.grid.dragging && !self.grid.decelerating && !self.refresh.refreshing) {
        [self.grid setContentOffset:CGPointMake(self.grid.contentOffset.x, -self.grid.adjustedContentInset.top) animated:NO];
        self.didApplyInitialOffset = YES;
    }
    self.appliedTopInset = inset.top;
}
- (void)viewDidLayoutSubviews {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf.view setNeedsLayout]; });
        return;
    }
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds; UIEdgeInsets safe = self.view.safeAreaInsets;
    CGRect next = CGRectMake(safe.left+8, 0, MAX(0, b.size.width-safe.left-safe.right-16), MAX(0, b.size.height));
    if (fabs(self.grid.frame.size.width - next.size.width) > 0.5) [self.grid.collectionViewLayout invalidateLayout];
    self.grid.frame = next;
    [self syncGridInsetsResetOffset:NO];
    CGFloat emptyTop = self.appliedTopInset + 64;
    self.empty.frame = CGRectMake(safe.left+24, emptyTop, MAX(0, b.size.width-safe.left-safe.right-48), 120);
    self.launchOverlay.frame = self.view.bounds;
    self.launchSpinner.center = CGPointMake(CGRectGetMidX(self.launchOverlay.bounds), CGRectGetMidY(self.launchOverlay.bounds));
    UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)self.grid.collectionViewLayout;
    layout.minimumLineSpacing = [self lineSpacing];
    layout.headerReferenceSize = CGSizeZero;
    [self installNavButton];
    [self setNativeSearchHidden:!self.nativeMode];
}
- (void)viewWillAppear:(BOOL)animated {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf viewWillAppear:animated]; });
        return;
    }
    [super viewWillAppear:animated];
    [self attachWatchers];
    [self installNavButton];
    [self requestReload];
    [self syncNativeSearch];
}
- (void)viewDidDisappear:(BOOL)animated {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf viewDidDisappear:animated]; });
        return;
    }
    [super viewDidDisappear:animated];
    [self cancelLaunchKeepingGrid:YES];
    UINavigationController *nav = self.host.navigationController;
    if (self.host.presentedViewController) return;
    if (nav && (nav.topViewController != self.host || nav.viewControllers.count > 1)) return;
    if (self.nativeMode) [self showGrid];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        UITraitCollection *previous = previousTraitCollection;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf traitCollectionDidChange:previous]; });
        return;
    }
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self.icons removeAllObjects];
        self.displaySignature = nil;
        [self requestReload];
    }
}
- (void)reloadNotification:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        NSNotification *retained = note;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf reloadNotification:retained]; });
        return;
    }
    [self attachWatchers];
    [self installNavButton];
    [self requestReload];
}
- (void)contentSizeChanged:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        NSNotification *retained = note;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf contentSizeChanged:retained]; });
        return;
    }
    self.empty.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    [self.grid.collectionViewLayout invalidateLayout];
    [self.grid reloadData];
}
- (void)keyboardChanged:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        NSNotification *retained = note;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf keyboardChanged:retained]; });
        return;
    }
    CGRect end = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:end fromView:nil];
    CGFloat overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(local));
    if (CGRectGetMinY(local) >= CGRectGetMaxY(self.view.bounds) - 1) overlap = 0;
    self.keyboardOverlap = overlap;
    [self.view setNeedsLayout];
}
- (void)pulledRefresh {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf pulledRefresh]; });
        return;
    }
    self.displaySignature = nil;
    [self.icons removeAllObjects];
    [self reloadApps];
}
- (void)requestReload {
    if (!NSThread.isMainThread) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf requestReload]; });
        return;
    }
    if (self.reloadPending) return;
    self.reloadPending = YES;
    __weak NGGrid *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NGGrid *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.reloadPending = NO;
        if (!strongSelf.nativeMode && strongSelf.viewIfLoaded.window) [strongSelf reloadApps];
    });
}
- (NSArray<NSString *> *)signatureForEntries:(NSArray<NGEntry *> *)entries {
    NSUserDefaults *prefs = NGAppGroupDefaults();
    NSMutableArray *signature = [NSMutableArray arrayWithObjects:
        [NSString stringWithFormat:@"sort:%@", NGEffectiveSort()],
        [NSString stringWithFormat:@"order:%@", [[prefs arrayForKey:@"LCCustomSortOrder"] componentsJoinedByString:@","] ?: @""],
        [NSString stringWithFormat:@"dark:%d", [prefs boolForKey:@"darkModeIcon"]],
        [NSString stringWithFormat:@"group:%d", [NGPrefs() boolForKey:NGPrefGrouped]],
        nil];
    for (NGEntry *e in entries) {
        [signature addObject:[NSString stringWithFormat:@"%@|%@|%@|%d|%d|%@|%@|%@",
            e.url.path, e.name, e.bundleId, e.locked, e.running,
            e.lastLaunched ?: @"", e.installationDate ?: @"", e.containerFolder ?: @""]];
    }
    return signature;
}
- (void)reloadApps {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf reloadApps]; });
        return;
    }
    NSUInteger ticket = ++self.reloadGeneration;
    NSArray<NSURL *> *roots = NGRoots();
    __weak NGGrid *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NGEntry *> *fresh = NGReadEntriesFromRoots(roots);
        dispatch_async(dispatch_get_main_queue(), ^{
            NGGrid *grid = weakSelf;
            if (!grid || ticket != grid.reloadGeneration) return;
            NGAnnotateRunning(fresh);
            NSArray<NGEntry *> *sorted = NGSortEntries(fresh);
            NSArray *signature = [grid signatureForEntries:sorted];
            grid.all = sorted;
            [grid.refresh endRefreshing];
            if ([grid.displaySignature isEqualToArray:signature]) return;
            grid.displaySignature = signature;
            [grid.icons removeAllObjects];
            [grid applyFilter];
        });
    });
}
- (void)collectNativeSearchViews:(UIView *)root into:(NSMutableArray<UIView *> *)views {
    if (!root) return;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count) {
        UIView *view = queue.lastObject;
        [queue removeLastObject];
        if (view == self.view || [view isDescendantOfView:self.view]) continue;
        if ([view isKindOfClass:UISearchBar.class] && view != self.searchBar) {
            if (![views containsObject:view]) [views addObject:view];
            continue;
        }
        [queue addObjectsFromArray:view.subviews];
    }
}
- (void)setNativeSearchHidden:(BOOL)hidden {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf setNativeSearchHidden:hidden]; });
        return;
    }
    @try {
        if (!hidden) {
            for (UIView *view in self.hiddenNativeSearchViews) view.hidden = NO;
            [self.hiddenNativeSearchViews removeAllObjects];
            return;
        }
        NSMutableArray<UIView *> *found = [NSMutableArray new];
        [self collectNativeSearchViews:self.host.navigationController.navigationBar into:found];
        [self collectNativeSearchViews:self.host.view into:found];
        for (UIView *view in found) {
            view.hidden = YES;
            if (![self.hiddenNativeSearchViews containsObject:view]) [self.hiddenNativeSearchViews addObject:view];
        }
    } @catch (NSException *exception) {
        (void)exception;
    }
}
- (void)syncNativeSearch {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf syncNativeSearch]; });
        return;
    }
    [self setNativeSearchHidden:!self.nativeMode];
    if (self.searchBar && ![self.searchBar.text ?: @"" isEqualToString:self.query ?: @""]) {
        self.searchBar.text = self.query ?: @"";
    }
}
- (void)nativeSearchChanged:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        NSNotification *retained = note;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf nativeSearchChanged:retained]; });
        return;
    }
    if (!self.nativeMode) [self setNativeSearchHidden:YES];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.query = searchText ?: @"";
    [self applyFilter];
}
- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:YES animated:YES];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    [searchBar setShowsCancelButton:NO animated:YES];
}
- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    searchBar.text = @"";
    self.query = @"";
    [searchBar resignFirstResponder];
    [searchBar setShowsCancelButton:NO animated:YES];
    [self applyFilter];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.searchBar resignFirstResponder];
    [self.searchBar setShowsCancelButton:NO animated:YES];
}
- (void)applyFilter {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf applyFilter]; });
        return;
    }
    NSString *text = self.query ?: @"";
    NSMutableArray *filtered = [NSMutableArray new];
    for (NGEntry *e in self.all) {
        if (text.length && !([e.name localizedCaseInsensitiveContainsString:text] || [e.bundleId localizedCaseInsensitiveContainsString:text] || [e.folder localizedCaseInsensitiveContainsString:text])) continue;
        [filtered addObject:e];
    }
    self.shown = filtered;
    if ([NGPrefs() boolForKey:NGPrefGrouped]) {
        NSMutableArray *priv = [NSMutableArray new], *shared = [NSMutableArray new];
        for (NGEntry *e in filtered) [(e.shared ? shared : priv) addObject:e];
        NSMutableArray *sections = [NSMutableArray new];
        NSMutableArray *titles = [NSMutableArray new];
        if (priv.count) { [sections addObject:priv]; [titles addObject:@"Private"]; }
        if (shared.count) { [sections addObject:shared]; [titles addObject:@"Shared"]; }
        self.sections = sections;
        self.sectionTitles = titles;
    } else {
        self.sections = filtered.count ? @[filtered] : @[];
        self.sectionTitles = @[@""];
    }
    CGPoint offset = self.grid.contentOffset;
    self.empty.hidden = self.shown.count != 0;
    BOOL searchEditing = self.searchBar.isFirstResponder;
    [self.grid reloadData];
    [self.grid layoutIfNeeded];
    if (searchEditing) [self.searchBar becomeFirstResponder];
    CGFloat maxY = MAX(0, self.grid.contentSize.height - self.grid.bounds.size.height + self.grid.adjustedContentInset.bottom);
    offset.y = MIN(MAX(-self.grid.adjustedContentInset.top, offset.y), maxY);
    [self.grid setContentOffset:offset animated:NO];
}
- (NGEntry *)entryAtIndexPath:(NSIndexPath *)path {
    if (path.section <= 0) return nil;
    NSInteger appSection = path.section - 1;
    if (appSection >= (NSInteger)self.sections.count) return nil;
    NSArray *items = self.sections[appSection];
    if (path.item >= (NSInteger)items.count) return nil;
    return items[path.item];
}
- (void)applySettings {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf applySettings]; });
        return;
    }
    self.displaySignature = nil;
    [self.grid.collectionViewLayout invalidateLayout];
    if (self.all) {
        self.all = NGSortEntries(self.all);
        [self applyFilter];
    } else {
        [self requestReload];
    }
    [self installNavButton];
    [self.view setNeedsLayout];
}
- (UIMenu *)appsMenu {
    __weak NGGrid *weakSelf = self;
    UIAction *grid = [UIAction actionWithTitle:@"Grid" image:[UIImage systemImageNamed:@"square.grid.2x2"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showGrid]; }];
    UIAction *list = [UIAction actionWithTitle:@"List" image:[UIImage systemImageNamed:@"list.bullet"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showNative]; }];
    grid.state = self.nativeMode ? UIMenuElementStateOff : UIMenuElementStateOn;
    list.state = self.nativeMode ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIMenu *viewMenu = [UIMenu menuWithTitle:@"View" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[grid, list]];
    NSString *mode = [NGPrefs() stringForKey:NGPrefSortMode] ?: @"sync";
    NSMutableArray *sorts = [NSMutableArray new];
    NSArray *pairs = @[@[@"Sync with LiveContainer", @"sync"], @[@"Alphabetical", @"alphabetical"], @[@"Recently Launched", @"last_launched"], @[@"Custom", @"custom"]];
    for (NSArray *pair in pairs) {
        UIAction *action = [UIAction actionWithTitle:pair[0] image:nil identifier:nil handler:^(__kindof UIAction *a) {
            [NGPrefs() setObject:pair[1] forKey:NGPrefSortMode];
            [weakSelf applySettings];
        }];
        action.state = [mode isEqualToString:pair[1]] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [sorts addObject:action];
    }
    UIMenu *sortMenu = [UIMenu menuWithTitle:@"Sort" image:[UIImage systemImageNamed:@"arrow.up.arrow.down"] identifier:nil options:0 children:sorts];
    UIAction *group = [UIAction actionWithTitle:@"Group Private / Shared" image:[UIImage systemImageNamed:@"rectangle.3.group"] identifier:nil handler:^(__kindof UIAction *a) {
        BOOL on = ![NGPrefs() boolForKey:NGPrefGrouped];
        [NGPrefs() setBool:on forKey:NGPrefGrouped];
        [weakSelf applySettings];
    }];
    group.state = [NGPrefs() boolForKey:NGPrefGrouped] ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *settings = [UIAction actionWithTitle:@"Grid Settings" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showSettings]; }];
    return [UIMenu menuWithTitle:@"Apps" children:@[viewMenu, sortMenu, group, settings]];
}
- (BOOL)isOurMenuButton:(UIBarButtonItem *)item {
    return item && (item == self.menuButton || item.tag == NGNavItemTag || [item.accessibilityIdentifier isEqualToString:NGNavItemID]);
}
- (BOOL)itemUsesTrailingGroups:(UINavigationItem *)item {
    return [item respondsToSelector:@selector(trailingItemGroups)] && item.trailingItemGroups.count > 0;
}
- (BOOL)barButtonHasGroup:(UIBarButtonItem *)button {
    return button && [button respondsToSelector:@selector(buttonGroup)] && button.buttonGroup != nil;
}
- (BOOL)trailingGroupsContainOurButton:(UINavigationItem *)item {
    for (UIBarButtonItemGroup *group in item.trailingItemGroups) {
        for (UIBarButtonItem *button in group.barButtonItems) {
            if ([self isOurMenuButton:button]) return YES;
        }
    }
    return NO;
}
- (NSArray<UINavigationItem *> *)candidateNavigationItems {
    NSMutableArray<UINavigationItem *> *items = [NSMutableArray new];
    void (^add)(UINavigationItem *) = ^(UINavigationItem *item) {
        if (item && ![items containsObject:item]) [items addObject:item];
    };
    UINavigationController *nav = self.host.navigationController;
    add(nav.navigationBar.topItem);
    add(nav.navigationBar.items.lastObject);
    add(nav.topViewController.navigationItem);
    add(self.host.navigationItem);
    return items;
}
- (void)installNavButtonOnItem:(UINavigationItem *)item {
    if (!item || !self.menuButton || gUpdatingBarItems) return;
    @try {
        if ([self itemUsesTrailingGroups:item] && [item respondsToSelector:@selector(setTrailingItemGroups:)]) {
            if ([self trailingGroupsContainOurButton:item] || [self barButtonHasGroup:self.menuButton]) return;
            UIBarButtonItemGroup *ours = [[UIBarButtonItemGroup alloc] initWithBarButtonItems:@[self.menuButton] representativeItem:nil];
            NSArray<UIBarButtonItemGroup *> *groups = [item.trailingItemGroups arrayByAddingObject:ours];
            gUpdatingBarItems = YES;
            item.trailingItemGroups = groups;
            gUpdatingBarItems = NO;
            return;
        }
        NSMutableArray *items = [item.rightBarButtonItems mutableCopy] ?: [NSMutableArray new];
        if (item.rightBarButtonItem && items.count == 0) [items addObject:item.rightBarButtonItem];
        NSMutableArray *cleaned = [NSMutableArray new];
        BOOL present = NO;
        for (UIBarButtonItem *existing in items) {
            if ([self isOurMenuButton:existing]) {
                if (present) continue;
                present = YES;
                [cleaned addObject:self.menuButton];
                continue;
            }
            if (existing) [cleaned addObject:existing];
        }
        if (!present) {
            if ([self barButtonHasGroup:self.menuButton]) return;
            [cleaned addObject:self.menuButton];
        }
        if (present && cleaned.count == items.count) {
            BOOL same = YES;
            for (NSUInteger i = 0; i < cleaned.count; i++) if (cleaned[i] != items[i]) { same = NO; break; }
            if (same) return;
        }
        gUpdatingBarItems = YES;
        item.rightBarButtonItems = cleaned;
        gUpdatingBarItems = NO;
    } @catch (NSException *exception) {
        gUpdatingBarItems = NO;
        NSLog(@"[LCNativeGrid %@] Skipped nav button attach: %@", NGVersion, exception.reason);
    }
}
- (void)installNavButton {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf installNavButton]; });
        return;
    }
    if (NGInstallingNav || gUpdatingBarItems) return;
    NGCurrentGrid = self;
    if (!self.menuButton) {
        self.menuButton = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:[self appsMenu]];
        self.menuButton.accessibilityIdentifier = NGNavItemID;
        self.menuButton.accessibilityLabel = @"Grid options";
        self.menuButton.tag = NGNavItemTag;
    } else {
        self.menuButton.menu = [self appsMenu];
    }
    NGInstallingNav = YES;
    @try {
        for (UINavigationItem *item in [self candidateNavigationItems]) [self installNavButtonOnItem:item];
    } @catch (NSException *exception) {
        NSLog(@"[LCNativeGrid %@] Skipped nav button install: %@", NGVersion, exception.reason);
    }
    NGInstallingNav = NO;
    gUpdatingBarItems = NO;
}
- (void)restoreNativeScroll {
    UIScrollView *scroll = self.nativeScroll;
    if (!scroll) return;
    scroll.alpha = self.originalAlpha;
    scroll.userInteractionEnabled = self.originalInteraction;
    scroll.accessibilityElementsHidden = self.originalAccessibilityHidden;
    if (self.returnGesture) [scroll removeGestureRecognizer:self.returnGesture];
    self.returnGesture = nil;
}
- (void)deactivateScrollConstraints {
    if (self.scrollConstraints.count) [NSLayoutConstraint deactivateConstraints:self.scrollConstraints];
    self.scrollConstraints = nil;
    self.constrainedScroll = nil;
}
- (void)restoreNativeOffset {
    UIScrollView *scroll = self.nativeScroll;
    if (!scroll || !self.savedNativeOffsetValid) return;
    [scroll setContentOffset:self.savedNativeOffset animated:NO];
    self.savedNativeOffsetValid = NO;
}
- (void)mountReplacing:(UIScrollView *)scroll {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        UIScrollView *retained = scroll;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mountReplacing:retained]; });
        return;
    }
    if (!scroll || !scroll.superview || !self.host || self.host.navigationController.topViewController != self.host) return;
    [self installNavButton];
    if (self.nativeScroll != scroll) {
        [self restoreNativeScroll];
        [self deactivateScrollConstraints];
        self.nativeScroll = scroll;
        self.originalAlpha = scroll.alpha;
        self.originalInteraction = scroll.userInteractionEnabled;
        self.originalAccessibilityHidden = scroll.accessibilityElementsHidden;
    }
    if (self.nativeMode) {
        self.view.hidden = YES;
        [self setNativeSearchHidden:NO];
        if (!self.returnGesture) {
            self.returnGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(showGrid)];
            self.returnGesture.numberOfTapsRequired = 2;
            self.returnGesture.numberOfTouchesRequired = 2;
            self.returnGesture.cancelsTouchesInView = NO;
            [scroll addGestureRecognizer:self.returnGesture];
        }
        return;
    }
    UIView *parent = scroll.superview;
    BOOL needsRemount = self.view.superview != parent || self.constrainedScroll != scroll || self.scrollConstraints.count != 4;
    if (needsRemount) {
        [self deactivateScrollConstraints];
        [self.view removeFromSuperview];
        self.view.translatesAutoresizingMaskIntoConstraints = NO;
        [parent insertSubview:self.view aboveSubview:scroll];
        NSLayoutConstraint *leading = [self.view.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor];
        NSLayoutConstraint *trailing = [self.view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor];
        NSLayoutConstraint *top = [self.view.topAnchor constraintEqualToAnchor:scroll.topAnchor];
        NSLayoutConstraint *bottom = [self.view.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor];
        self.scrollConstraints = @[leading, trailing, top, bottom];
        [NSLayoutConstraint activateConstraints:self.scrollConstraints];
        self.constrainedScroll = scroll;
        self.didApplyInitialOffset = NO;
    }
    if (self.returnGesture) { [scroll removeGestureRecognizer:self.returnGesture]; self.returnGesture = nil; }
    scroll.accessibilityElementsHidden = YES;
    self.view.hidden = NO;
    [self setNativeSearchHidden:YES];
    [self syncGridInsetsResetOffset:YES];
    [self syncNativeSearch];
    [self requestReload];
    [self installNavButton];
}
- (void)showLaunchIndicator {
    self.launchOverlay.hidden = NO;
    [self.launchSpinner startAnimating];
    self.view.userInteractionEnabled = NO;
}
- (void)hideLaunchIndicator {
    [self.launchSpinner stopAnimating];
    self.launchOverlay.hidden = YES;
    self.view.userInteractionEnabled = YES;
}
- (void)cancelLaunchKeepingGrid:(BOOL)restoreOffset {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf cancelLaunchKeepingGrid:restoreOffset]; });
        return;
    }
    self.launchPending = NO;
    self.settingsSeek = NO;
    ++self.launchGeneration;
    [self hideLaunchIndicator];
    if (restoreOffset) [self restoreNativeOffset];
}
- (void)showNative {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showNative]; });
        return;
    }
    [self cancelLaunchKeepingGrid:YES];
    [self.view endEditing:YES];
    [self.searchBar resignFirstResponder];
    self.nativeMode = YES;
    self.view.hidden = YES;
    [self setNativeSearchHidden:NO];
    [self restoreNativeScroll];
    if (self.nativeScroll) [self mountReplacing:self.nativeScroll];
    [self installNavButton];
}
- (void)showGrid {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showGrid]; });
        return;
    }
    if (!self.nativeMode) return;
    self.nativeMode = NO;
    self.displaySignature = nil;
    if (self.nativeScroll) [self mountReplacing:self.nativeScroll];
    [self installNavButton];
}
- (void)showSettings {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showSettings]; });
        return;
    }
    if (self.presentedViewController || self.host.presentedViewController) return;
    NGSettingsController *settings = [NGSettingsController new];
    settings.grid = self;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    UIViewController *presenter = self.host ?: self;
    [presenter presentViewController:nav animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView {
    return MAX((NSInteger)self.sections.count, 1) + 1;
}
- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)section {
    if (section <= 0 || section - 1 >= (NSInteger)self.sections.count) return 0;
    return self.sections[section - 1].count;
}
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout referenceSizeForHeaderInSection:(NSInteger)section {
    CGFloat width = MAX(collectionView.bounds.size.width, 1);
    if (section == 0) return CGSizeMake(width, 52);
    if ([NGPrefs() boolForKey:NGPrefGrouped] && section - 1 < (NSInteger)self.sectionTitles.count && self.sectionTitles[section - 1].length) {
        return CGSizeMake(width, 34);
    }
    return CGSizeZero;
}
- (NSString *)captionForEntry:(NGEntry *)entry {
    if (!entry) return @"";
    NSString *name = entry.name ?: @"";
    NSUInteger sameName = 0, sameFolder = 0;
    for (NGEntry *other in self.all) {
        if ([other.name isEqualToString:entry.name]) sameName++;
        if ([other.folder isEqualToString:entry.folder]) sameFolder++;
    }
    if (sameFolder > 1) name = [name stringByAppendingString:entry.shared ? @" · Shared" : @" · Private"];
    else if (sameName > 1) name = [name stringByAppendingFormat:@" · %@", entry.folder.stringByDeletingPathExtension];
    return name;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        NGSearchHeader *header = [collectionView dequeueReusableSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"search" forIndexPath:indexPath];
        if (self.searchBar && self.searchBar.superview != header) {
            [self.searchBar removeFromSuperview];
            [header addSubview:self.searchBar];
        }
        if (self.searchBar) {
            self.searchBar.frame = CGRectInset(header.bounds, 0, 2);
            if (![self.searchBar.text ?: @"" isEqualToString:self.query ?: @""]) self.searchBar.text = self.query ?: @"";
        }
        return header;
    }
    NGHeader *header = [collectionView dequeueReusableSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"header" forIndexPath:indexPath];
    NSInteger appSection = indexPath.section - 1;
    header.title.text = (appSection >= 0 && appSection < (NSInteger)self.sectionTitles.count) ? self.sectionTitles[appSection] : @"";
    header.title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    return header;
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)path {
    NGCell *cell = (NGCell *)[cv dequeueReusableCellWithReuseIdentifier:@"app" forIndexPath:path];
    NGEntry *entry = [self entryAtIndexPath:path];
    if (!entry) return cell;
    NSString *caption = [self captionForEntry:entry];
    BOOL showNames = [NGPrefs() boolForKey:NGPrefShowNames];
    NSInteger lines = MAX(1, [NGPrefs() integerForKey:NGPrefLabelLines]);
    cell.caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    cell.caption.text = caption;
    cell.accessibilityLabel = caption;
    cell.representedPath = entry.url.path;
    BOOL showBadges = [NGPrefs() boolForKey:NGPrefShowBadges];
    if (showBadges && entry.running) { cell.badge.hidden = NO; cell.badge.text = @"▶"; cell.badge.backgroundColor = UIColor.systemGreenColor; }
    else if (showBadges && entry.locked) { cell.badge.hidden = NO; cell.badge.text = @"L"; cell.badge.backgroundColor = UIColor.systemOrangeColor; }
    else if (showBadges && entry.shared) { cell.badge.hidden = NO; cell.badge.text = @"S"; cell.badge.backgroundColor = UIColor.systemBlueColor; }
    else cell.badge.hidden = YES;
    CGFloat width = cv.bounds.size.width / MAX([self columnCountForWidth:cv.bounds.size.width], 1);
    [cell layoutForIcon:[self iconSizeForWidth:width] showName:showNames lines:lines];
    NSString *key = NGIconCacheKey(entry);
    UIImage *icon = [self.icons objectForKey:key];
    if (icon) { cell.icon.image = icon; return cell; }
    cell.icon.image = [UIImage systemImageNamed:@"app.fill"];
    __weak NGGrid *weakSelf = self;
    __weak NGCell *weakCell = cell;
    NSString *wanted = entry.url.path;
    BOOL dark = NGDarkIcon();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *disk = NGIconFromDisk(entry, dark);
        dispatch_async(dispatch_get_main_queue(), ^{
            NGGrid *grid = weakSelf;
            NGCell *strongCell = weakCell;
            UIImage *loaded = disk ?: NGIcon(entry);
            if (loaded && grid) [grid.icons setObject:loaded forKey:key];
            if (strongCell && [strongCell.representedPath isEqualToString:wanted]) strongCell.icon.image = loaded ?: [UIImage systemImageNamed:@"app.fill"];
        });
    });
    return cell;
}
- (CGSize)collectionView:(UICollectionView *)cv layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    NSInteger columns = [self columnCountForWidth:cv.bounds.size.width];
    CGFloat width = cv.bounds.size.width / MAX(columns, 1);
    CGFloat s = [self iconSizeForWidth:width];
    BOOL showNames = [NGPrefs() boolForKey:NGPrefShowNames];
    NSInteger lines = MAX(1, [NGPrefs() integerForKey:NGPrefLabelLines]);
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    CGFloat caption = showNames ? MIN(40, MAX(16, ceil(font.lineHeight) * lines)) : 0;
    return CGSizeMake(width >= 1 ? floor(width) : 1, s + caption + 12);
}
- (NSURL *)launchURL:(NGEntry *)entry {
    NSString *scheme = NGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme");
    if (![scheme isKindOfClass:NSString.class] || !scheme.length) return nil;
    NSURLComponents *c = [NSURLComponents new]; c.scheme = scheme; c.host = @"livecontainer-launch";
    NSMutableArray *items = [NSMutableArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder]];
    if (entry.containerFolder.length) [items addObject:[NSURLQueryItem queryItemWithName:@"container-folder-name" value:entry.containerFolder]];
    c.queryItems = items;
    return c.URL;
}
- (void)nativeLaunchFallback:(NSString *)message {
    [self cancelLaunchKeepingGrid:YES];
    [self showNative];
    UIViewController *host = self.host;
    if (!host.viewIfLoaded.window || host.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Use the native list" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}
- (BOOL)openNativeSettingsOnBanner:(UIViewController *)banner {
    SEL s = NSSelectorFromString(@"bannerDoubleTapped:");
    if (![banner respondsToSelector:s]) return NO;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] init];
    @try {
        ((void(*)(id,SEL,id))objc_msgSend)(banner, s, tap);
        return YES;
    } @catch (NSException *exception) {
        (void)exception;
        return NO;
    }
}
- (void)seekNativeRunForEntry:(NGEntry *)entry identity:(NSArray<NSString *> *)identity scroll:(UIScrollView *)scroll ticket:(NSUInteger)ticket step:(NSUInteger)step settledAtBottom:(BOOL)settled {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        __weak UIScrollView *weakScroll = scroll;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf seekNativeRunForEntry:entry identity:identity scroll:weakScroll ticket:ticket step:step settledAtBottom:settled];
        });
        return;
    }
    if (ticket != self.launchGeneration || !self.launchPending) return;
    if (!NGHost() || self.nativeMode || !self.viewIfLoaded.window || !scroll || !scroll.window ||
        scroll != self.nativeScroll || self.host.navigationController.topViewController != self.host) {
        [self cancelLaunchKeepingGrid:YES];
        return;
    }
    NSUInteger count = 0;
    UIViewController *banner = NGFindNativeBanner(self.host, scroll, identity, &count);
    UIControl *control = banner ? NGNativeRunControl(banner.viewIfLoaded, banner) : nil;
    if (count > 1) {
        [self nativeLaunchFallback:@"This app cannot be matched uniquely to a native banner (for example it has a duplicate)."];
        return;
    }
    if (count == 1 && banner) {
        NSArray *verified = NGUniqueNativeIdentity(entry);
        if (!verified || ![identity isEqualToArray:verified]) {
            [self nativeLaunchFallback:@"The app's native identity has changed."];
            return;
        }
        if (self.settingsSeek) {
            self.launchPending = NO;
            self.settingsSeek = NO;
            [self hideLaunchIndicator];
            if (![self openNativeSettingsOnBanner:banner]) {
                [self nativeLaunchFallback:@"Could not open LiveContainer's app settings from the grid."];
                return;
            }
            [self restoreNativeOffset];
            return;
        }
        if (!control) {
            [self nativeLaunchFallback:@"Could not locate a unique active Run button for this app. Choose it in the native list."];
            return;
        }
        if (!control.enabled || !control.userInteractionEnabled) {
            if (step >= 80) {
                [self nativeLaunchFallback:@"The app is busy or its native identity has changed."];
                return;
            }
            __weak NGGrid *weakSelf = self;
            __weak UIScrollView *weakScroll = scroll;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.18*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
                NGGrid *grid = weakSelf;
                UIScrollView *sc = weakScroll;
                if (!grid || !sc) return;
                [grid seekNativeRunForEntry:entry identity:identity scroll:sc ticket:ticket step:step+1 settledAtBottom:settled];
            });
            return;
        }
        self.launchPending = NO;
        [self hideLaunchIndicator];
        NSLog(@"[LCNativeGrid %@] Dispatching genuine native Run control",NGVersion);
        [control sendActionsForControlEvents:UIControlEventTouchUpInside];
        __weak NGGrid *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
            [weakSelf restoreNativeOffset];
        });
        return;
    }
    if (step >= 80 || settled) {
        [self nativeLaunchFallback:self.settingsSeek ? @"Could not locate this app to open settings. Choose it in the native list." : @"Could not locate a unique active Run button for this app. Choose it in the native list."];
        return;
    }
    CGFloat top = -scroll.adjustedContentInset.top;
    CGFloat bottom = MAX(top,scroll.contentSize.height-CGRectGetHeight(scroll.bounds)+scroll.adjustedContentInset.bottom);
    CGFloat advance = MAX(80,CGRectGetHeight(scroll.bounds)*0.72);
    CGFloat next = step == 0 ? top : MIN(bottom,scroll.contentOffset.y+advance);
    BOOL atBottom = step > 0 && fabs(next-scroll.contentOffset.y) < 1;
    if (!atBottom) [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,next) animated:NO];
    __weak NGGrid *weakSelf = self;
    __weak UIScrollView *weakScroll = scroll;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((atBottom ? 0.26 : 0.12)*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
        NGGrid *grid = weakSelf;
        UIScrollView *sc = weakScroll;
        if (!grid || !sc) return;
        [grid seekNativeRunForEntry:entry identity:identity scroll:sc ticket:ticket step:step+1 settledAtBottom:atBottom];
    });
}
- (void)beginSeekForEntry:(NGEntry *)entry settings:(BOOL)settings {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf beginSeekForEntry:entry settings:settings]; });
        return;
    }
    if (!NGHost() || self.nativeMode || self.launchPending || self.host.navigationController.topViewController != self.host) return;
    if (!self.nativeScroll) {
        [self nativeLaunchFallback:@"The native app list is not available yet."];
        return;
    }
    if (!NGVisibleInfo(entry.url)) { [self reloadApps]; return; }
    NSArray<NSString *> *identity = NGUniqueNativeIdentity(entry);
    if (!identity) {
        [self nativeLaunchFallback:@"This app cannot be matched uniquely to a native banner (for example it has a duplicate)."];
        return;
    }
    [self.view endEditing:YES];
    self.savedNativeOffset = self.nativeScroll.contentOffset;
    self.savedNativeOffsetValid = YES;
    self.launchPending = YES;
    self.settingsSeek = settings;
    [self showLaunchIndicator];
    NSUInteger ticket = ++self.launchGeneration;
    [self seekNativeRunForEntry:entry identity:identity scroll:self.nativeScroll ticket:ticket step:0 settledAtBottom:NO];
}
- (void)launchEntry:(NGEntry *)entry {
    NGHaptic(UIImpactFeedbackStyleMedium);
    [self beginSeekForEntry:entry settings:NO];
}
- (void)openSettingsForEntry:(NGEntry *)entry {
    NGHaptic(UIImpactFeedbackStyleLight);
    [self beginSeekForEntry:entry settings:YES];
}
- (void)selectContainer:(NGContainer *)container forEntry:(NGEntry *)entry {
    if (![NSThread isMainThread]) {
        __weak NGGrid *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf selectContainer:container forEntry:entry]; });
        return;
    }
    if (!container.folderName.length) return;
    entry.containerFolder = container.folderName;
    NSURL *metaURL = [entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    NSMutableDictionary *meta = [[NSDictionary dictionaryWithContentsOfURL:metaURL] mutableCopy] ?: [NSMutableDictionary new];
    meta[@"LCDataUUID"] = container.folderName;
    [meta writeToURL:metaURL atomically:YES];
    self.displaySignature = nil;
    [self requestReload];
}
- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)path {
    [cv deselectItemAtIndexPath:path animated:NO];
    if (self.launchPending) return;
    NGEntry *entry = [self entryAtIndexPath:path];
    if (!entry) return;
    NGHaptic(UIImpactFeedbackStyleLight);
    [self launchEntry:entry];
}
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)cv contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
    NGEntry *entry = [self entryAtIndexPath:path];
    if (!entry) return nil;
    NGHaptic(UIImpactFeedbackStyleLight);
    __weak NGGrid *weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:path previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *run = [UIAction actionWithTitle:@"Launch" image:[UIImage systemImageNamed:@"play.fill"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf launchEntry:entry]; }];
        UIAction *settings = [UIAction actionWithTitle:@"App Settings" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf openSettingsForEntry:entry]; }];
        UIAction *copy = [UIAction actionWithTitle:@"Copy Launch URL" image:[UIImage systemImageNamed:@"link"] identifier:nil handler:^(__kindof UIAction *a) {
            NSURL *url = [weakSelf launchURL:entry]; if (url) UIPasteboard.generalPasteboard.string = url.absoluteString;
        }];
        NSMutableArray *children = [NSMutableArray arrayWithObjects:run, settings, copy, nil];
        if (entry.containers.count > 1) {
            NSMutableArray *containerActions = [NSMutableArray new];
            for (NGContainer *container in entry.containers) {
                UIAction *action = [UIAction actionWithTitle:container.name image:nil identifier:nil handler:^(__kindof UIAction *a) {
                    [weakSelf selectContainer:container forEntry:entry];
                }];
                action.state = [container.folderName isEqualToString:entry.containerFolder] ? UIMenuElementStateOn : UIMenuElementStateOff;
                [containerActions addObject:action];
            }
            [children addObject:[UIMenu menuWithTitle:@"Container" image:[UIImage systemImageNamed:@"shippingbox"] identifier:nil options:0 children:containerActions]];
        }
        UIAction *manage = [UIAction actionWithTitle:@"Native List" image:[UIImage systemImageNamed:@"list.bullet"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showNative]; }];
        UIAction *options = [UIAction actionWithTitle:@"Grid Settings" image:[UIImage systemImageNamed:@"ellipsis.circle"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showSettings]; }];
        [children addObject:manage];
        [children addObject:options];
        return [UIMenu menuWithTitle:entry.name children:children];
    }];
}
- (UITargetedPreview *)previewForCellAtIndexPath:(NSIndexPath *)path collectionView:(UICollectionView *)cv {
    NGCell *cell = (NGCell *)[cv cellForItemAtIndexPath:path];
    if (![cell isKindOfClass:NGCell.class] || !cell.icon) return nil;
    UIPreviewParameters *params = [UIPreviewParameters new];
    params.backgroundColor = UIColor.clearColor;
    CGFloat radius = cell.icon.layer.cornerRadius;
    params.visiblePath = [UIBezierPath bezierPathWithRoundedRect:cell.icon.bounds cornerRadius:radius];
    return [[UITargetedPreview alloc] initWithView:cell.icon parameters:params];
}
- (NSIndexPath *)indexPathFromConfiguration:(UIContextMenuConfiguration *)configuration {
    id identifier = configuration.identifier;
    return [identifier isKindOfClass:NSIndexPath.class] ? identifier : nil;
}
- (UITargetedPreview *)collectionView:(UICollectionView *)collectionView previewForHighlightingContextMenuWithConfiguration:(UIContextMenuConfiguration *)configuration {
    NSIndexPath *path = [self indexPathFromConfiguration:configuration];
    return path ? [self previewForCellAtIndexPath:path collectionView:collectionView] : nil;
}
- (UITargetedPreview *)collectionView:(UICollectionView *)collectionView previewForDismissingContextMenuWithConfiguration:(UIContextMenuConfiguration *)configuration {
    NSIndexPath *path = [self indexPathFromConfiguration:configuration];
    return path ? [self previewForCellAtIndexPath:path collectionView:collectionView] : nil;
}
@end

static UIScrollView *NGFindScroll(UIView *banner, UIView *hostView) {
    for (UIView *p = banner.superview; p && p != hostView; p = p.superview) {
        if ([p isKindOfClass:UIScrollView.class] && ![p isKindOfClass:UICollectionView.class] &&
            ![p isKindOfClass:UITableView.class]) return (UIScrollView *)p;
    }
    return nil;
}
static void NGAttach(UIViewController *banner) {
    if (![NSThread isMainThread]) {
        UIViewController *retained = banner;
        dispatch_async(dispatch_get_main_queue(), ^{ NGAttach(retained); });
        return;
    }
    if (!banner.viewIfLoaded.window || !NGHost()) return;
    UINavigationController *nav = banner.navigationController;
    UIViewController *host = nav.topViewController;
    if (!nav || !host || [host isKindOfClass:NGGrid.class] || nav.viewControllers.count != 1) return;
    if (![banner.view isDescendantOfView:host.view]) return;
    BOOL contained = NO;
    for (UIViewController *p = banner; p; p = p.parentViewController) if (p == host) { contained = YES; break; }
    if (!contained) return;
    UIScrollView *scroll = NGFindScroll(banner.view,host.view);
    if (!scroll || !scroll.superview || ![scroll isDescendantOfView:host.view] || CGRectGetHeight(scroll.bounds) < 120) return;
    NGGrid *current = objc_getAssociatedObject(host,&NGGridKey);
    if (current) [current installNavButton];
    if (current && current.nativeScroll == scroll &&
        (current.nativeMode || (current.view.superview == scroll.superview && !current.view.hidden && current.constrainedScroll == scroll))) return;
    if (objc_getAssociatedObject(host,&NGPendingKey)) return;
    objc_setAssociatedObject(host,&NGPendingKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakHost = host;
    __weak UIScrollView *weakScroll = scroll;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *h = weakHost; UIScrollView *sc = weakScroll;
        if (!h) return;
        objc_setAssociatedObject(h,&NGPendingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sc || !sc.superview || !sc.window || h.navigationController.topViewController != h || ![sc isDescendantOfView:h.view]) return;
        NGGrid *grid = objc_getAssociatedObject(h,&NGGridKey);
        if (!grid) {
            BOOL anyApp = NO;
            for (NSURL *root in NGRoots()) {
                for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]) {
                    if ([url.pathExtension isEqualToString:@"app"] && NGVisibleInfo(url)) { anyApp = YES; break; }
                }
                if (anyApp) break;
            }
            if (!anyApp) return;
            grid = [NGGrid new]; grid.host = h;
            objc_setAssociatedObject(h,&NGGridKey,grid,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [h addChildViewController:grid];
            [grid mountReplacing:sc];
            [grid didMoveToParentViewController:h];
            NSLog(@"[LCNativeGrid %@] Replaced Apps scroll viewport",NGVersion);
        } else {
            [grid mountReplacing:sc];
        }
        [grid installNavButton];
    });
}
static void (*NGOriginalAppear)(id,SEL,BOOL);
static void (*NGOriginalLayout)(id,SEL);
static void NGAppear(UIViewController *self,SEL cmd,BOOL animated) {
    NGOriginalAppear(self,cmd,animated);
    if (![NSThread isMainThread]) {
        UIViewController *retained = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            NGAttach(retained);
            UIViewController *host = retained.navigationController.topViewController;
            NGGrid *grid = host ? objc_getAssociatedObject(host,&NGGridKey) : nil;
            if (grid) { [grid installNavButton]; [grid requestReload]; }
        });
        return;
    }
    NGAttach(self);
    UIViewController *host = self.navigationController.topViewController;
    NGGrid *grid = host ? objc_getAssociatedObject(host,&NGGridKey) : nil;
    if (grid) { [grid installNavButton]; [grid requestReload]; }
}
static void NGLayout(id self,SEL cmd) {
    NGOriginalLayout(self,cmd);
    if (![NSThread isMainThread]) {
        id retained = self;
        dispatch_async(dispatch_get_main_queue(), ^{ NGAttach(retained); });
        return;
    }
    NGAttach(self);
}
static IMP NGHook(Class cls, SEL selector, IMP replacement) {
    Method method = class_getInstanceMethod(cls,selector); if (!method) return NULL;
    IMP original = method_getImplementation(method);
    if (!class_addMethod(cls,selector,replacement,method_getTypeEncoding(method))) original = method_setImplementation(method,replacement);
    return original;
}

static void (*NGOriginalSetRightItems)(id,SEL,NSArray *,BOOL);
static void (*NGOriginalSetRightItemsPlain)(id,SEL,NSArray *);
static void (*NGOriginalSetRightItem)(id,SEL,UIBarButtonItem *,BOOL);
static void (*NGOriginalSetTrailingGroups)(id,SEL,NSArray *);
static void NGReinjectNavButton(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ NGReinjectNavButton(); });
        return;
    }
    if (NGInstallingNav || gUpdatingBarItems) return;
    NGGrid *grid = NGCurrentGrid;
    if (!grid || !grid.host.viewIfLoaded.window) return;
    if (grid.host.navigationController.topViewController != grid.host) return;
    [grid installNavButton];
}
static void NGSetRightItems(UINavigationItem *self, SEL cmd, NSArray *items, BOOL animated) {
    NGOriginalSetRightItems(self, cmd, items, animated);
    NGReinjectNavButton();
}
static void NGSetRightItemsPlain(UINavigationItem *self, SEL cmd, NSArray *items) {
    NGOriginalSetRightItemsPlain(self, cmd, items);
    NGReinjectNavButton();
}
static void NGSetRightItem(UINavigationItem *self, SEL cmd, UIBarButtonItem *item, BOOL animated) {
    NGOriginalSetRightItem(self, cmd, item, animated);
    NGReinjectNavButton();
}
static void NGSetTrailingGroups(UINavigationItem *self, SEL cmd, NSArray *groups) {
    NGOriginalSetTrailingGroups(self, cmd, groups);
    NGReinjectNavButton();
}
static void NGInstallNavHooks(void) {
    static BOOL hooked = NO;
    if (hooked) return;
    Class cls = UINavigationItem.class;
    if (class_getInstanceMethod(cls, @selector(setRightBarButtonItems:animated:))) {
        NGOriginalSetRightItems = (void(*)(id,SEL,NSArray *,BOOL))NGHook(cls, @selector(setRightBarButtonItems:animated:), (IMP)NGSetRightItems);
    }
    if (class_getInstanceMethod(cls, @selector(setRightBarButtonItems:))) {
        NGOriginalSetRightItemsPlain = (void(*)(id,SEL,NSArray *))NGHook(cls, @selector(setRightBarButtonItems:), (IMP)NGSetRightItemsPlain);
    }
    if (class_getInstanceMethod(cls, @selector(setRightBarButtonItem:animated:))) {
        NGOriginalSetRightItem = (void(*)(id,SEL,UIBarButtonItem *,BOOL))NGHook(cls, @selector(setRightBarButtonItem:animated:), (IMP)NGSetRightItem);
    }
    if (class_getInstanceMethod(cls, @selector(setTrailingItemGroups:))) {
        NGOriginalSetTrailingGroups = (void(*)(id,SEL,NSArray *))NGHook(cls, @selector(setTrailingItemGroups:), (IMP)NGSetTrailingGroups);
    }
    hooked = YES;
}
static void NGInstall(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ NGInstall(); });
        return;
    }
    static BOOL installed = NO;
    if (installed || !NGHost()) return;
    NGInstallNavHooks();
    Class cls = NSClassFromString(@"LiveContainerSwiftUI.LCAppBannerViewController");
    if (!cls) cls = NSClassFromString(@"LiveContainer.LCAppBannerViewController");
    if (!cls) cls = NSClassFromString(@"LCAppBannerViewController");
    if (!cls || ![cls isSubclassOfClass:UIViewController.class]) return;
    if (!class_getInstanceMethod(cls,@selector(viewDidAppear:)) || !class_getInstanceMethod(cls,@selector(viewDidLayoutSubviews))) return;
    NGBannerClass = cls;
    NGOriginalAppear = (void(*)(id,SEL,BOOL))NGHook(cls,@selector(viewDidAppear:),(IMP)NGAppear);
    NGOriginalLayout = (void(*)(id,SEL))NGHook(cls,@selector(viewDidLayoutSubviews),(IMP)NGLayout);
    installed = YES;
    NSLog(@"[LCNativeGrid %@] Native banner hooks installed",NGVersion);
}
__attribute__((constructor)) static void NGStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NGRegisterDefaults();
        NGInstall();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { NGInstall(); }];
    });
}
