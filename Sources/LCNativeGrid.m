#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <fcntl.h>
#import <unistd.h>

// Host-only, read-only launcher. Native LiveContainer owns actual launch/auth.
static NSString *const NGColumns = @"LCNativeGrid.columns";
static char NGGridKey, NGPendingKey;
static NSString *const NGVersion = @"0.2.2-diagnostic";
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

static BOOL NGDiagSkipGrid;
static BOOL NGDiagInitialized;
static NSURL *NGDiagURL(NSString *file) {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return [docs URLByAppendingPathComponent:file];
}
static void NGDiagLog(NSString *format, ...) NS_FORMAT_FUNCTION(1,2);
static void NGDiagLog(NSString *format, ...) {
    if (!NGDiagInitialized || !NSThread.isMainThread) return;
    va_list args;
    va_start(args,format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"%.2f [%@] %@\n",NSDate.date.timeIntervalSince1970,NGDiagSkipGrid ? @"native-only" : @"grid",message];
    NSURL *url = NGDiagURL(@"LCNativeGrid-diagnostics.txt");
    if (!url) return;
    @try {
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm fileExistsAtPath:url.path]) [fm createFileAtPath:url.path contents:nil attributes:nil];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:url.path];
        [handle seekToEndOfFile];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    } @catch (__unused NSException *e) {}
}
static void NGDiagInitialize(void) {
    if (NGDiagInitialized || !NGHost()) return;
    NGDiagInitialized = YES;
    NSURL *flag = NGDiagURL(@"LCNativeGrid-native-test.flag");
    NGDiagSkipGrid = flag && [NSFileManager.defaultManager fileExistsAtPath:flag.path];
    NSURL *log = NGDiagURL(@"LCNativeGrid-diagnostics.txt");
    NSNumber *size = [NSFileManager.defaultManager attributesOfItemAtPath:log.path error:NULL][NSFileSize];
    if (size.unsignedLongLongValue > 262144) [NSData.data writeToURL:log atomically:YES];
    NSBundle *bundle = NGGet(NSUserDefaults.class,@"lcMainBundle");
    NGDiagLog(@"SESSION START pid=%d LC=%@ iOS=%@ tweak=%@",getpid(),
        bundle.infoDictionary[@"CFBundleShortVersionString"],UIDevice.currentDevice.systemVersion,NGVersion);
}
static void NGDiagNativeNext(void) {
    NSURL *flag = NGDiagURL(@"LCNativeGrid-native-test.flag");
    BOOL ok = flag && [NSData.data writeToURL:flag atomically:YES];
    NGDiagLog(@"native-only next launch requested: %@",ok ? @"OK" : @"FAILED");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:ok ? @"Native-only test ready" : @"Could not enable native-only test"
        message:ok ? @"Fully quit and reopen LiveContainer, test two apps and the LCSwitcher drawer, then share LCNativeGrid-diagnostics.txt from Files. To restore grid, delete LCNativeGrid-native-test.flag in the same folder and restart." : @"Check that LiveContainer's Documents folder is accessible."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    // Present from the existing key window; no window or controller is created for logging.
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w.isKeyWindow || !w.rootViewController) continue;
            UIViewController *top = w.rootViewController;
            while (top.presentedViewController) top = top.presentedViewController;
            [top presentViewController:a animated:YES completion:nil];
            return;
        }
    }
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
    [sheet addAction:[UIAlertAction actionWithTitle:@"Next launch: native-only test" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { NGDiagNativeNext(); }]];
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
- (void)launchEntry:(NGEntry *)entry {
    if (!NGHost() || self.nativeMode || self.host.navigationController.topViewController != self.host) return;
    BOOL valid = NO;
    for (NGEntry *fresh in NGRead()) if ([fresh.url.path isEqualToString:entry.url.path] && [fresh.folder isEqualToString:entry.folder]) { valid = YES; break; }
    if (!valid) { [self reloadApps]; return; }
    NSURL *url = [self launchURL:entry];
    if (!url) return;
    [self.view endEditing:YES];
    NGDiagLog(@"grid launch via native URL route");
    // The native hosting controller stays active and receives the deep link.
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
        if (!success && self.view.window && !self.presentedViewController) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Launch failed" message:@"Try the native list." preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
        }
    }];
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
        UIAction *diagnose = [UIAction actionWithTitle:@"Next launch: native-only test" image:[UIImage systemImageNamed:@"stethoscope"] identifier:nil handler:^(__kindof UIAction *a) { NGDiagNativeNext(); }];
        return [UIMenu menuWithTitle:entry.name children:@[run,copy,manage,options,diagnose]];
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
            NGDiagLog(@"mount: host=%@ scroll=%@ parent=%@ childrenBefore=%lu",NSStringFromClass(h.class),NSStringFromClass(sc.class),NSStringFromClass(sc.superview.class),(unsigned long)h.childViewControllers.count);
            [h addChildViewController:grid];
            [grid mountReplacing:sc];
            [grid didMoveToParentViewController:h];
            NGDiagLog(@"mount: childrenAfter=%lu nativeAlpha=%.2f nativeInteraction=%d",(unsigned long)h.childViewControllers.count,sc.alpha,sc.userInteractionEnabled);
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

// Read only: compare switcher arguments with the native registry.
static Class NGClass(NSString *name) {
    return NSClassFromString(name) ?: NSClassFromString([@"LiveContainer." stringByAppendingString:name]) ?:
        NSClassFromString([@"LiveContainerSwiftUI." stringByAppendingString:name]);
}
static NSString *NGString(id obj) {
    return [obj isKindOfClass:NSString.class] && [obj length] ? obj : nil;
}
static BOOL NGIsUsing(Class manager, NSString *uuid) {
    SEL sel = NSSelectorFromString(@"isUsingWithContainer:");
    return uuid.length && [manager respondsToSelector:sel] &&
        ((BOOL(*)(id,SEL,id))objc_msgSend)(manager,sel,uuid);
}
static NSArray<NSString *> *NGSwitcherContainers(id app) {
    NSMutableOrderedSet<NSString *> *uuids = [NSMutableOrderedSet new];
    NSString *uuid = NGString(NGGet(app,@"dataUUID"));
    if (uuid) [uuids addObject:uuid];
    NSString *path = NGString(NGGet(app,@"appPath"));
    if (path.length) {
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"LCAppInfo.plist"]];
        id containers = meta[@"LCContainers"];
        if ([containers isKindOfClass:NSArray.class]) {
            for (id container in containers) {
                if (![container isKindOfClass:NSDictionary.class]) continue;
                NSString *folder = NGString(container[@"folderName"]);
                if (folder) [uuids addObject:folder];
            }
        }
    }
    return uuids.array;
}

static NSInteger NGDiagMultitaskMode = -1;
static void (*NGDiagOriginalMode)(id,SEL,BOOL);
static NSArray *(*NGDiagOriginalScenes)(id,SEL);
static id (*NGDiagOriginalTop)(id,SEL);
static void (*NGDiagOriginalReload)(id,SEL,NSArray *,NSString *,NSString *,NSSet *);
static NSUInteger NGDiagCount(id collection) {
    return [collection respondsToSelector:@selector(count)] ? [collection count] : 0;
}
static void NGDiagMode(id self,SEL cmd,BOOL hidden) {
    NGDiagMultitaskMode = hidden;
    NGDiagOriginalMode(self,cmd,hidden);
}
static NSArray *NGDiagScenes(id self,SEL cmd) {
    NSArray *result = NGDiagOriginalScenes(self,cmd);
    static NSUInteger last = NSUIntegerMax;
    NSUInteger count = NGDiagCount(result);
    if (last != count) { last = count; NGDiagLog(@"switcher allActiveDecoratedSceneVCs=%lu",(unsigned long)count); }
    return result;
}
static id NGDiagTop(id self,SEL cmd) {
    id result = NGDiagOriginalTop(self,cmd);
    NGDiagLog(@"switcher topmostVisibleDecoratedSceneVC=%d dataUUIDPresent=%d",result!=nil,NGString(NGGet(result,@"dataUUID"))!=nil);
    return result;
}
static void NGDiagReload(id self,SEL cmd,NSArray *apps,NSString *folder,NSString *foreground,NSSet *running) {
    if (NSThread.isMainThread) {
        @try {
            Class manager = NGClass(@"MultitaskManager");
            SEL activeSel = NSSelectorFromString(@"isMultitasking");
            NSInteger active = [manager respondsToSelector:activeSel] ? ((BOOL(*)(id,SEL))objc_msgSend)(manager,activeSel) : -1;
            NSUInteger defaultPresent=0, switcherMatched=0, switcherFgMatched=0, folderMatched=0, registryDefault=0, registryAny=0;
            for (id app in apps) {
                NSString *uuid=NGString(NGGet(app,@"dataUUID"));
                NSString *appFolder=NGString(NGGet(app,@"folderName"));
                if (uuid) {
                    defaultPresent++;
                    if ([running containsObject:uuid]) switcherMatched++;
                    if ([uuid isEqualToString:foreground]) switcherFgMatched++;
                    if (NGIsUsing(manager,uuid)) registryDefault++;
                }
                if (appFolder && [appFolder isEqualToString:folder]) folderMatched++;
                for (NSString *candidate in NGSwitcherContainers(app)) {
                    if (NGIsUsing(manager,candidate)) { registryAny++; break; }
                }
            }
            NGDiagLog(@"drawer reload: mode=%ld managerActive=%ld registrySelector=%d apps=%lu defaultUUID=%lu suppliedRunning=%lu suppliedForeground=%d suppliedFolder=%d matchedRunning=%lu matchedForeground=%lu matchedFolder=%lu registryDefaultApps=%lu registryAnyContainerApps=%lu",
                (long)NGDiagMultitaskMode,(long)active,[manager respondsToSelector:NSSelectorFromString(@"isUsingWithContainer:")],
                (unsigned long)NGDiagCount(apps),(unsigned long)defaultPresent,(unsigned long)NGDiagCount(running),
                NGString(foreground)!=nil,NGString(folder)!=nil,(unsigned long)switcherMatched,(unsigned long)switcherFgMatched,
                (unsigned long)folderMatched,(unsigned long)registryDefault,(unsigned long)registryAny);
        } @catch (__unused NSException *e) { NGDiagLog(@"drawer inspection exception"); }
    }
    NGDiagOriginalReload(self,cmd,apps,folder,foreground,running);
}
static BOOL NGDiagnosticHasMethod(Class cls, SEL selector, unsigned int argc) {
    Method method = cls ? class_getInstanceMethod(cls,selector) : NULL;
    return method && method_getNumberOfArguments(method) == argc;
}
static void NGDiagnosticInstall(void) {
    Class drawer = NSClassFromString(@"LCSwitcherDrawerView");
    Class controller = NSClassFromString(@"LCSwitcherOverlayController");
    SEL reload = NSSelectorFromString(@"reloadWithApps:runningFolder:foregroundUUID:runningUUIDs:");
    SEL mode = NSSelectorFromString(@"setAutoRotateRowHidden:");
    SEL scenes = NSSelectorFromString(@"allActiveDecoratedSceneVCs");
    SEL top = NSSelectorFromString(@"topmostVisibleDecoratedSceneVC");
    if (!NGDiagOriginalReload && NGDiagnosticHasMethod(drawer,reload,6))
        NGDiagOriginalReload = (void(*)(id,SEL,NSArray *,NSString *,NSString *,NSSet *))NGHook(drawer,reload,(IMP)NGDiagReload);
    if (!NGDiagOriginalMode && NGDiagnosticHasMethod(drawer,mode,3))
        NGDiagOriginalMode = (void(*)(id,SEL,BOOL))NGHook(drawer,mode,(IMP)NGDiagMode);
    if (!NGDiagOriginalScenes && NGDiagnosticHasMethod(controller,scenes,2))
        NGDiagOriginalScenes = (NSArray *(*)(id,SEL))NGHook(controller,scenes,(IMP)NGDiagScenes);
    if (!NGDiagOriginalTop && NGDiagnosticHasMethod(controller,top,2))
        NGDiagOriginalTop = (id(*)(id,SEL))NGHook(controller,top,(IMP)NGDiagTop);
    static NSInteger previous=-1;
    NSInteger mask = (drawer!=nil) | ((controller!=nil)<<1) | ((NGDiagOriginalReload!=NULL)<<2) |
        ((NGDiagOriginalMode!=NULL)<<3) | ((NGDiagOriginalScenes!=NULL)<<4) | ((NGDiagOriginalTop!=NULL)<<5);
    if (previous != mask) {
        previous=mask;
        NGDiagLog(@"LCSwitcher hooks: drawerClass=%d controllerClass=%d reload=%d mode=%d scenes=%d top=%d",
            drawer!=nil,controller!=nil,NGDiagOriginalReload!=NULL,NGDiagOriginalMode!=NULL,NGDiagOriginalScenes!=NULL,NGDiagOriginalTop!=NULL);
    }
}
static void NGInstall(void) {
    if (!NGHost()) return;
    NGDiagInitialize();
    NGDiagnosticInstall();
    static BOOL installed = NO;
    if (installed || NGDiagSkipGrid) return;
    Class cls = NSClassFromString(@"LiveContainerSwiftUI.LCAppBannerViewController");
    if (!cls) cls = NSClassFromString(@"LiveContainer.LCAppBannerViewController");
    if (!cls) cls = NSClassFromString(@"LCAppBannerViewController");
    if (!cls || ![cls isSubclassOfClass:UIViewController.class]) return;
    if (!class_getInstanceMethod(cls,@selector(viewDidAppear:)) || !class_getInstanceMethod(cls,@selector(viewDidLayoutSubviews))) return;
    NGOriginalAppear = (void(*)(id,SEL,BOOL))NGHook(cls,@selector(viewDidAppear:),(IMP)NGAppear);
    NGOriginalLayout = (void(*)(id,SEL))NGHook(cls,@selector(viewDidLayoutSubviews),(IMP)NGLayout);
    installed = YES;
    NGDiagLog(@"native banner hooks installed");
    NSLog(@"[LCNativeGrid %@] Native banner hooks installed",NGVersion);
}
__attribute__((constructor)) static void NGStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NGInstall();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { NGInstall(); }];
    });
}
