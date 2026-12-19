#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <fcntl.h>
#import <unistd.h>
#import <math.h>

// Host-only, read-only launcher. Native LiveContainer owns actual launch/auth.
static NSString *const NGColumns = @"LCNativeGrid.columns";
static char NGGridKey, NGPendingKey;
static NSString *const NGVersion = @"0.3.0";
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
    // Unexpected non-scalar metadata is treated as restricted.
    return value != nil && (![value respondsToSelector:@selector(boolValue)] || [value boolValue]);
}
static NSDictionary *NGVisibleInfo(NSURL *url) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"Info.plist"]];
    NSURL *metaURL = [url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfURL:metaURL];
    // Fail closed on missing/corrupt LC metadata, and never list hidden apps.
    if (!info || !meta || NGFlag(info[@"isHidden"]) || NGFlag(meta[@"isHidden"])) return nil;
    return info;
}
@interface NGEntry : NSObject
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,copy) NSString *name;
@property(nonatomic,copy) NSString *folder;
@property(nonatomic,copy) NSString *bundleId;
@property(nonatomic,strong) NSDate *lastLaunched;
@property(nonatomic,strong) NSDate *installationDate;
@property(nonatomic) BOOL locked;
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

 // Native banners are UIKit views hosted by SwiftUI. Match only a unique
 // on-disk identity; cloning the same app/version/name requires the stock list.
static NSString *NGNonempty(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}
static NSArray<NSString *> *NGNativeIdentity(NSURL *url) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"Info.plist"]];
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"LCAppInfo.plist"]];
    if (!info) return nil;
    NSString *name = NGNonempty(info[@"CFBundleDisplayName"]) ?: NGNonempty(info[@"CFBundleName"]) ?: NGNonempty(info[@"CFBundleExecutable"]);
    NSString *version = NGNonempty(info[@"CFBundleShortVersionString"]) ?: NGNonempty(info[@"CFBundleVersion"]) ?: @"Unknown";
    NSString *bundle = NGFlag(meta[@"doUseLCBundleId"]) ? NGNonempty(meta[@"LCOrignalBundleIdentifier"]) :
        (NGNonempty(info[@"LCBundleIdentifier"]) ?: NGNonempty(info[@"CFBundleIdentifier"]));
    if (!name || !bundle) return nil;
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
// Match the exact name/version slots of LCAppBannerRootView's detail stack,
// not arbitrary remark/container text that could coincidentally match another app.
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
static UIControl *NGFindNativeRun(UIViewController *host, UIScrollView *scroll, NSArray<NSString *> *identity, NSUInteger *count) {
    if (!host || !scroll.window || !NGBannerClass) return nil;
    NSMutableArray<UIViewController *> *queue = [NSMutableArray arrayWithObject:host];
    UIControl *found = nil;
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
        found = NGNativeRunControl(v,vc);
    }
    return found;
}

static NSArray<NGEntry *> *NGRead(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *roots = NGRoots();
    NSMutableDictionary *counts = [NSMutableDictionary new];
    NSMutableSet *paths = [NSMutableSet new];
    NSMutableArray *entries = [NSMutableArray new];
    for (NSURL *root in roots) {
        for (NSURL *url in [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]) {
            if (![url.pathExtension isEqualToString:@"app"]) continue;
            NSString *path = url.URLByResolvingSymlinksInPath.path;
            if ([paths containsObject:path]) continue;
            [paths addObject:path];
            NSString *folder = url.lastPathComponent;
            counts[folder] = @([counts[folder] integerValue] + 1);
            NSDictionary *info = NGVisibleInfo(url);
            if (!info) continue;
            NGEntry *entry = [NGEntry new];
            entry.url = url; entry.folder = folder;
            id name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
            entry.name = [name isKindOfClass:NSString.class] ? name : folder.stringByDeletingPathExtension;
            NSDictionary *meta = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"LCAppInfo.plist"]];
            entry.locked = NGFlag(meta[@"isLocked"]) || NGFlag(info[@"isLocked"]);
            entry.bundleId = [info[@"CFBundleIdentifier"] isKindOfClass:NSString.class] ? info[@"CFBundleIdentifier"] : @"";
            if ([meta[@"lastLaunched"] isKindOfClass:NSDate.class]) entry.lastLaunched = meta[@"lastLaunched"];
            if ([meta[@"installationDate"] isKindOfClass:NSDate.class]) entry.installationDate = meta[@"installationDate"];
            [entries addObject:entry];
        }
    }
    NSMutableArray *safe = [NSMutableArray new];
    for (NGEntry *entry in entries) if ([counts[entry.folder] integerValue] == 1) [safe addObject:entry];
    NSUserDefaults *prefs = NGGet(NSClassFromString(@"LCUtils"), @"appGroupUserDefault");
    NSString *sort = [prefs stringForKey:@"LCAppSortType"];
    NSArray *order = [prefs arrayForKey:@"LCCustomSortOrder"] ?: @[];
    [safe sortUsingComparator:^NSComparisonResult(NGEntry *a, NGEntry *b) {
        if ([sort isEqualToString:@"custom"]) {
            NSUInteger ai = [order indexOfObject:[NSString stringWithFormat:@"%@:%@",a.bundleId,a.folder]];
            NSUInteger bi = [order indexOfObject:[NSString stringWithFormat:@"%@:%@",b.bundleId,b.folder]];
            if (ai != bi) return ai < bi ? NSOrderedAscending : NSOrderedDescending;
        }
        if ([sort isEqualToString:@"last_launched"] || [sort isEqualToString:@"installationDate"]) {
            NSDate *ad = [sort isEqualToString:@"last_launched"] ? a.lastLaunched : a.installationDate;
            NSDate *bd = [sort isEqualToString:@"last_launched"] ? b.lastLaunched : b.installationDate;
            if (ad && !bd) return NSOrderedAscending;
            if (!ad && bd) return NSOrderedDescending;
            if (ad && bd && [ad compare:bd] != NSOrderedSame) return [bd compare:ad];
        }
        return [sort isEqualToString:@"reverse_alphabetical"] ?
            [b.name localizedStandardCompare:a.name] : [a.name localizedStandardCompare:b.name];
    }];
    return safe;
}
static UIImage *NGIcon(NGEntry *entry) {
    // LC's provider supports asset catalogs and the currently selected icon style.
    SEL s = NSSelectorFromString(@"generateIconForBundleURL:style:hasBorder:");
    if ([UIImage.class respondsToSelector:s]) {
        @try {
            UIImage *image = ((id(*)(id,SEL,id,NSInteger,BOOL))objc_msgSend)(UIImage.class,s,entry.url,0,NO);
            if (image) return image;
        } @catch (NSException *exception) { (void)exception; }
    }
    for (NSString *name in @[@"AppIcon60x60@3x.png", @"AppIcon60x60@2x.png", @"AppIcon76x76@2x~ipad.png"]) {
        UIImage *im = [UIImage imageWithContentsOfFile:[entry.url URLByAppendingPathComponent:name].path];
        if (im) return im;
    }
    return [UIImage systemImageNamed:@"app.fill"];
}

@interface NGCell : UICollectionViewCell
@property(nonatomic,strong) UIImageView *icon;
@property(nonatomic,strong) UILabel *caption;
@end
@implementation NGCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _icon = [UIImageView new]; _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.clipsToBounds = YES; _icon.backgroundColor = UIColor.secondarySystemBackgroundColor;
        _caption = [UILabel new]; _caption.font = [UIFont systemFontOfSize:11];
        _caption.textAlignment = NSTextAlignmentCenter; _caption.textColor = UIColor.labelColor;
        _caption.numberOfLines = 1; _caption.adjustsFontSizeToFitWidth = YES; _caption.minimumScaleFactor = 0.8;
        [self.contentView addSubview:_icon]; [self.contentView addSubview:_caption];
        self.isAccessibilityElement = YES; self.accessibilityTraits = UIAccessibilityTraitButton;
    } return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat s = w <= 10 ? 0 : (w-10 < 66 ? w-10 : 66);
    _icon.frame = CGRectMake((w-s)/2,4,s,s); _icon.layer.cornerRadius = s*0.22;
    _caption.frame = CGRectMake(0,s+9,w,18);
}
- (void)setHighlighted:(BOOL)highlighted { [super setHighlighted:highlighted]; self.contentView.alpha = highlighted ? 0.55 : 1; }
@end

@interface NGGrid : UIViewController <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UISearchBarDelegate>
@property(nonatomic,strong) UICollectionView *grid;
@property(nonatomic,strong) UISearchBar *search;
@property(nonatomic,strong) UILabel *empty;
@property(nonatomic,strong) NSArray<NGEntry *> *all;
@property(nonatomic,strong) NSArray<NGEntry *> *shown;
@property(nonatomic,strong) NSCache *icons;
@property(nonatomic) NSInteger columns;
@property(nonatomic,weak) UIScrollView *nativeScroll;
@property(nonatomic,weak) UIViewController *host;
@property(nonatomic) BOOL nativeMode;
@property(nonatomic) BOOL reloadPending;
@property(nonatomic) BOOL launchPending;
@property(nonatomic) NSUInteger launchGeneration;
@property(nonatomic) CGFloat originalAlpha;
@property(nonatomic) BOOL originalInteraction;
@property(nonatomic) BOOL originalAccessibilityHidden;
@property(nonatomic,strong) UITapGestureRecognizer *returnGesture;
@property(nonatomic,strong) NSMutableArray *watchers;
@property(nonatomic,copy) NSArray<NSString *> *displaySignature;
- (void)mountReplacing:(UIScrollView *)scroll;
- (void)requestReload;
- (void)showGrid;
- (void)showNative;
@end
@implementation NGGrid
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Apps";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.columns = [NSUserDefaults.standardUserDefaults integerForKey:NGColumns] == 5 ? 5 : 4;
    self.icons = [NSCache new]; self.icons.countLimit = 200;
    self.search = [UISearchBar new]; self.search.placeholder = @"Search apps"; self.search.delegate = self;
    self.search.searchBarStyle = UISearchBarStyleMinimal;
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 0; layout.minimumLineSpacing = 12;
    self.grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    self.grid.backgroundColor = UIColor.systemBackgroundColor;
    self.grid.alwaysBounceVertical = YES;
    self.grid.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever; self.grid.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.grid.dataSource = self; self.grid.delegate = self;
    [self.grid registerClass:NGCell.class forCellWithReuseIdentifier:@"app"];
    self.empty = [UILabel new]; self.empty.textColor = UIColor.secondaryLabelColor; self.empty.textAlignment = NSTextAlignmentCenter;
    self.empty.numberOfLines = 0; self.empty.text = @"No matching apps\nLong press here for grid settings or the native list.";
    [self.view addSubview:self.search]; [self.view addSubview:self.grid]; [self.view addSubview:self.empty];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadNotification:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadNotification:) name:NSUserDefaultsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(nativeSearchChanged:) name:UITextFieldTextDidChangeNotification object:nil];
    self.watchers = [NSMutableArray new];
    for (NSURL *root in NGRoots()) {
        int fd = open(root.fileSystemRepresentation, O_EVTONLY);
        if (fd < 0) continue;
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE, dispatch_get_main_queue());
        if (!source) { close(fd); continue; }
        __weak NGGrid *weakSelf = self;
        dispatch_source_set_event_handler(source, ^{ [weakSelf requestReload]; });
        dispatch_source_set_cancel_handler(source, ^{ close(fd); });
        [self.watchers addObject:source];
        dispatch_resume(source);
    }
    // A long press on empty space also offers grid options.
    UILongPressGestureRecognizer *blank = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(blankLongPress:)];
    blank.cancelsTouchesInView = NO;
    [self.empty addGestureRecognizer:blank];
    self.empty.userInteractionEnabled = YES;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (dispatch_source_t source in self.watchers) dispatch_source_cancel(source);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds; UIEdgeInsets insets = self.view.safeAreaInsets;
    // The replacement occupies precisely the original scroll viewport, including
    // safe areas, but is never mounted over a navigation or tab bar.
    CGFloat top = insets.top;
    self.search.frame = CGRectMake(insets.left+8,top,MAX(0,b.size.width-insets.left-insets.right-16),52);
    CGRect next = CGRectMake(insets.left+12,top+52,MAX(0,b.size.width-insets.left-insets.right-24),MAX(0,b.size.height-top-insets.bottom-52));
    if (self.grid.frame.size.width != next.size.width) [self.grid.collectionViewLayout invalidateLayout];
    self.grid.frame = next;
    self.empty.frame = CGRectMake(insets.left+24,top+76,MAX(0,b.size.width-insets.left-insets.right-48),100);
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self requestReload]; }
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.launchPending = NO;
    ++self.launchGeneration;
    // Return to the grid after leaving Apps (including native management).
    if (self.nativeMode) [self showGrid];
}
- (void)reloadNotification:(NSNotification *)note { [self requestReload]; }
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
- (void)reloadApps {
    NSArray *fresh = NGRead();
    NSMutableArray *signature = [NSMutableArray new];
    for (NGEntry *e in fresh) {
        [signature addObject:[NSString stringWithFormat:@"%@|%@|%d",e.url.path,e.name,e.locked]];
    }
    self.all = fresh;
    if ([self.displaySignature isEqualToArray:signature]) return;
    self.displaySignature = signature;
    [self.icons removeAllObjects];
    [self searchBar:self.search textDidChange:self.search.text ?: @""];
}
- (void)nativeSearchChanged:(NSNotification *)note {
    UITextField *field = note.object;
    if (![field isKindOfClass:UISearchTextField.class] || field == self.search.searchTextField) return;
    UINavigationController *nav = self.host.navigationController;
    if (nav.topViewController != self.host || ![field isDescendantOfView:nav.navigationBar]) return;
    self.search.text = field.text ?: @"";
    [self searchBar:self.search textDidChange:self.search.text];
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
- (void)mountReplacing:(UIScrollView *)scroll {
    // Only the app-list scroll view is substituted. No extra UIWindow, no
    // toolbar writes and no navigation push. The native SwiftUI host stays alive.
    if (!scroll.superview || !self.host || self.host.navigationController.topViewController != self.host) return;
    if (self.nativeScroll != scroll) {
        [self restoreNativeScroll];
        self.nativeScroll = scroll;
        self.originalAlpha = scroll.alpha;
        self.originalInteraction = scroll.userInteractionEnabled;
        self.originalAccessibilityHidden = scroll.accessibilityElementsHidden;
    }
    if (self.nativeMode) {
        self.view.hidden = YES;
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
    if (self.view.superview != parent) {
        [self.view removeFromSuperview];
        self.view.translatesAutoresizingMaskIntoConstraints = NO;
        [parent insertSubview:self.view aboveSubview:scroll];
        [NSLayoutConstraint activateConstraints:@[
            [self.view.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
            [self.view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
            [self.view.topAnchor constraintEqualToAnchor:scroll.topAnchor],
            [self.view.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor]
        ]];
    }
    if (self.returnGesture) { [scroll removeGestureRecognizer:self.returnGesture]; self.returnGesture = nil; }
    // The opaque sibling covers the list without changing its visibility or
    // interaction state. Native lifecycle/scene discovery remains intact.
    scroll.accessibilityElementsHidden = YES;
    self.view.hidden = NO;
    [self requestReload];
}
- (void)showNative {
    self.launchPending = NO;
    ++self.launchGeneration;
    [self.view endEditing:YES];
    self.nativeMode = YES;
    self.view.hidden = YES;
    [self restoreNativeScroll];
    [self mountReplacing:self.nativeScroll];
}
- (void)showGrid {
    if (!self.nativeMode) return;
    self.nativeMode = NO;
    self.displaySignature = nil;
    [self mountReplacing:self.nativeScroll];
}
- (void)blankLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) [self showOptions];
}
- (void)showOptions {
    if (self.presentedViewController) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Grid settings" message:@"Use the native list for full app management. Double-tap it with two fingers to return to the grid." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *n in @[@4,@5]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ columns",n] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self.columns = n.integerValue;
            [NSUserDefaults.standardUserDefaults setInteger:self.columns forKey:NGColumns];
            [self.grid.collectionViewLayout invalidateLayout];
            [self.grid reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Native list" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self showNative]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)changeColumns {
    self.columns = self.columns == 4 ? 5 : 4;
    [NSUserDefaults.standardUserDefaults setInteger:self.columns forKey:NGColumns];
    [self.grid.collectionViewLayout invalidateLayout];
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    NSMutableArray *filtered = [NSMutableArray new];
    for (NGEntry *e in self.all) if (!text.length || ([e.name localizedCaseInsensitiveContainsString:text] || [e.bundleId localizedCaseInsensitiveContainsString:text])) [filtered addObject:e];
    self.shown = filtered; self.empty.hidden = self.shown.count != 0; [self.grid reloadData];
}
- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)section { return self.shown.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)path {
    NGCell *cell = (NGCell *)[cv dequeueReusableCellWithReuseIdentifier:@"app" forIndexPath:path];
    NGEntry *entry = self.shown[path.item];
    UIImage *icon = [self.icons objectForKey:entry.url.path];
    if (!icon) { icon = NGIcon(entry); if (icon) [self.icons setObject:icon forKey:entry.url.path]; }
    cell.icon.image = icon; cell.caption.text = entry.locked ? [@"🔒 " stringByAppendingString:entry.name] : entry.name;
    cell.accessibilityLabel = cell.caption.text; return cell;
}
- (CGSize)collectionView:(UICollectionView *)cv layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    CGFloat width = cv.bounds.size.width/self.columns;
    CGFloat s = width <= 10 ? 0 : (width-10 < 66 ? width-10 : 66);
    return CGSizeMake(width >= 1 ? (NSInteger)width : 1,s+32);
}
- (NSURL *)launchURL:(NGEntry *)entry {
    NSString *scheme = NGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme");
    if (![scheme isKindOfClass:NSString.class] || !scheme.length) return nil;
    NSURLComponents *c = [NSURLComponents new]; c.scheme = scheme; c.host = @"livecontainer-launch";
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder]];
    return c.URL;
}

- (void)nativeLaunchFallback:(NSString *)message {
    self.launchPending = NO;
    ++self.launchGeneration;
    [self showNative];
    UIViewController *host = self.host;
    if (!host.viewIfLoaded.window || host.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Use the native list" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}
- (void)seekNativeRunForEntry:(NGEntry *)entry identity:(NSArray<NSString *> *)identity scroll:(UIScrollView *)scroll ticket:(NSUInteger)ticket step:(NSUInteger)step settledAtBottom:(BOOL)settled {
    if (ticket != self.launchGeneration || !self.launchPending) return;
    if (!NGHost() || self.nativeMode || !self.viewIfLoaded.window || !scroll.window ||
        scroll != self.nativeScroll || self.host.navigationController.topViewController != self.host) {
        self.launchPending = NO;
        return;
    }
    // SwiftUI's LazyVStack realizes banners as its original scroll view moves.
    // The grid remains visible; do not dispatch an external URL or create a model.
    NSUInteger count = 0;
    UIControl *control = NGFindNativeRun(self.host,scroll,identity,&count);
    if (count == 1 && control) {
        NSArray *verified = NGUniqueNativeIdentity(entry);
        if (!control.enabled || !control.userInteractionEnabled || !verified ||
            ![identity isEqualToArray:verified]) {
            [self nativeLaunchFallback:@"The app is busy or its native identity has changed."];
            return;
        }
        self.launchPending = NO;
        NSLog(@"[LCNativeGrid %@] Dispatching genuine native Run control",NGVersion);
        // Keep the native row in place until its weak-self Task has begun.
        // This is the same target/action as a user tapping Run, including
        // selected-container handling, authentication, signing and multitask.
        [control sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
    if (step >= 80 || settled) {
        [self nativeLaunchFallback:@"Could not locate a unique active Run button for this app. Choose it in the native list."];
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
- (void)launchEntry:(NGEntry *)entry {
    if (!NGHost() || self.nativeMode || self.launchPending || self.host.navigationController.topViewController != self.host) return;
    BOOL valid = NO;
    for (NGEntry *fresh in NGRead()) if ([fresh.url.path isEqualToString:entry.url.path] && [fresh.folder isEqualToString:entry.folder]) { valid = YES; break; }
    if (!valid) { [self reloadApps]; return; }
    NSArray<NSString *> *identity = NGUniqueNativeIdentity(entry);
    if (!identity) {
        [self nativeLaunchFallback:@"This app cannot be matched uniquely to a native banner (for example it has a duplicate)."];
        return;
    }
    [self.view endEditing:YES];
    self.launchPending = YES;
    NSUInteger ticket = ++self.launchGeneration;
    [self seekNativeRunForEntry:entry identity:identity scroll:self.nativeScroll ticket:ticket step:0 settledAtBottom:NO];
}
- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)path {
    [cv deselectItemAtIndexPath:path animated:NO];
    if ((NSUInteger)path.item < self.shown.count) [self launchEntry:self.shown[path.item]];
}
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)cv contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
    if ((NSUInteger)path.item >= self.shown.count) return nil;
    NGEntry *entry = self.shown[path.item];
    __weak NGGrid *weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *run = [UIAction actionWithTitle:@"Run" image:[UIImage systemImageNamed:@"play.fill"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf launchEntry:entry]; }];
        UIAction *copy = [UIAction actionWithTitle:@"Copy launch URL" image:[UIImage systemImageNamed:@"link"] identifier:nil handler:^(__kindof UIAction *a) {
            NSURL *url = [weakSelf launchURL:entry]; if (url) UIPasteboard.generalPasteboard.string = url.absoluteString;
        }];
        UIAction *manage = [UIAction actionWithTitle:@"Open native list" image:[UIImage systemImageNamed:@"list.bullet"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showNative]; }];
        UIAction *options = [UIAction actionWithTitle:@"Grid settings" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil handler:^(__kindof UIAction *a) { [weakSelf showOptions]; }];
        return [UIMenu menuWithTitle:entry.name children:@[run,copy,manage,options]];
    }];
}
@end

// Banner lifecycle is a reliable marker for the actual Apps view. Replacing
// its enclosing SwiftUI scroll viewport avoids any global window discovery.
static UIScrollView *NGFindScroll(UIView *banner, UIView *hostView) {
    for (UIView *p = banner.superview; p && p != hostView; p = p.superview) {
        if ([p isKindOfClass:UIScrollView.class] && ![p isKindOfClass:UICollectionView.class] &&
            ![p isKindOfClass:UITableView.class]) return (UIScrollView *)p;
    }
    // A root scroll view is deliberately unsupported: replacing it could cover other tabs.
    return nil;
}
static void NGAttach(UIViewController *banner) {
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
    if (current && current.nativeScroll == scroll &&
        (current.nativeMode || (current.view.superview == scroll.superview && !current.view.hidden))) return;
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
            // If metadata cannot be read, keep the genuine list accessible.
            if (NGRead().count == 0) return;
            grid = [NGGrid new]; grid.host = h;
            objc_setAssociatedObject(h,&NGGridKey,grid,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [h addChildViewController:grid];
            [grid mountReplacing:sc];
            [grid didMoveToParentViewController:h];
            NSLog(@"[LCNativeGrid %@] Replaced Apps scroll viewport",NGVersion);
        } else {
            [grid mountReplacing:sc];
        }
    });
}
static void (*NGOriginalAppear)(id,SEL,BOOL);
static void (*NGOriginalLayout)(id,SEL);
static void NGAppear(UIViewController *self,SEL cmd,BOOL animated) {
    NGOriginalAppear(self,cmd,animated);
    NGAttach(self);
    UIViewController *host = self.navigationController.topViewController;
    NGGrid *grid = host ? objc_getAssociatedObject(host,&NGGridKey) : nil;
    if (grid) [grid requestReload];
}
static void NGLayout(id self,SEL cmd) { NGOriginalLayout(self,cmd); NGAttach(self); }
static IMP NGHook(Class cls, SEL selector, IMP replacement) {
    Method method = class_getInstanceMethod(cls,selector); if (!method) return NULL;
    IMP original = method_getImplementation(method);
    if (!class_addMethod(cls,selector,replacement,method_getTypeEncoding(method))) original = method_setImplementation(method,replacement);
    return original;
}

static void NGInstall(void) {
    static BOOL installed = NO;
    if (installed || !NGHost()) return;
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
        NGInstall();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { NGInstall(); }];
    });
}
