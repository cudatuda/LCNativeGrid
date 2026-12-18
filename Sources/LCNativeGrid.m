#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#else
#import "SDKShim.h"
#endif

// Host-only, read-only launcher. Native LiveContainer owns actual launch/auth.
static NSString *const NGColumns = @"LCNativeGrid.columns";
static char NGButtonKey;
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
@property(nonatomic) BOOL locked;
@end
@implementation NGEntry
@end

static NSArray<NGEntry *> *NGRead(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *roots = [NSMutableArray new];
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if (docs) [roots addObject:[docs URLByAppendingPathComponent:@"Applications"]];
    NSURL *group = NGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupPath");
    if ([group isKindOfClass:NSURL.class]) [roots addObject:[group URLByAppendingPathComponent:@"LiveContainer/Applications"]];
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
            [entries addObject:entry];
        }
    }
    NSMutableArray *safe = [NSMutableArray new];
    for (NGEntry *entry in entries) if ([counts[entry.folder] integerValue] == 1) [safe addObject:entry];
    [safe sortUsingComparator:^NSComparisonResult(NGEntry *a, NGEntry *b) { return [a.name localizedStandardCompare:b.name]; }];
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
    self.grid.alwaysBounceVertical = YES; self.grid.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.grid.dataSource = self; self.grid.delegate = self;
    [self.grid registerClass:NGCell.class forCellWithReuseIdentifier:@"app"];
    self.empty = [UILabel new]; self.empty.textColor = UIColor.secondaryLabelColor; self.empty.textAlignment = NSTextAlignmentCenter;
    self.empty.numberOfLines = 0; self.empty.text = @"No visible apps\nUse the native list for hidden or unsupported apps.";
    [self.view addSubview:self.search]; [self.view addSubview:self.grid]; [self.view addSubview:self.empty];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.grid.3x3"] style:UIBarButtonItemStylePlain target:self action:@selector(changeColumns)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadApps)]
    ];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds; UIEdgeInsets insets = self.view.safeAreaInsets;
    self.search.frame = CGRectMake(insets.left+8,insets.top,b.size.width-insets.left-insets.right-16,52);
    self.grid.frame = CGRectMake(insets.left+12,insets.top+52,b.size.width-insets.left-insets.right-24,b.size.height-insets.top-insets.bottom-52);
    self.empty.frame = CGRectMake(insets.left+24,insets.top+76,b.size.width-insets.left-insets.right-48,100);
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reloadApps]; }
- (void)reloadApps { self.all = NGRead(); [self.icons removeAllObjects]; [self searchBar:self.search textDidChange:self.search.text ?: @""]; }
- (void)changeColumns {
    self.columns = self.columns == 4 ? 5 : 4;
    [NSUserDefaults.standardUserDefaults setInteger:self.columns forKey:NGColumns];
    [self.grid.collectionViewLayout invalidateLayout];
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    NSMutableArray *filtered = [NSMutableArray new];
    for (NGEntry *e in self.all) if (!text.length || [e.name localizedCaseInsensitiveContainsString:text]) [filtered addObject:e];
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
- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)path {
    [cv deselectItemAtIndexPath:path animated:NO];
    NGEntry *entry = self.shown[path.item];
    BOOL valid = NO;
    for (NGEntry *fresh in NGRead()) if ([fresh.url.path isEqualToString:entry.url.path] && [fresh.folder isEqualToString:entry.folder]) { valid = YES; break; }
    if (!valid) { [self reloadApps]; return; }
    NSString *scheme = NGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme");
    if (![scheme isKindOfClass:NSString.class] || !scheme.length) return;
    NSURLComponents *c = [NSURLComponents new]; c.scheme = scheme; c.host = @"livecontainer-launch";
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder]];
    NSURL *url = c.URL; if (!url) return;
    // Return to the genuine app list BEFORE routing, so native alerts and
    // LCSwitcher don't have to interact with an extra presented controller.
    UINavigationController *nav = self.navigationController;
    NSArray<UIViewController *> *stack = nav.viewControllers;
    UIViewController *host = stack.count >= 2 ? stack[stack.count-2] : nil;
    [self.view endEditing:YES]; [nav popViewControllerAnimated:NO];
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
            if (!success && host.view.window && !host.presentedViewController) {
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Launch failed" message:@"Use the native LiveContainer list." preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [host presentViewController:a animated:YES completion:nil];
            }
        }];
    });
}
@end

@interface NGAction : NSObject
@property(nonatomic,weak) UINavigationController *nav;
@property(nonatomic,weak) UIViewController *host;
- (void)openGrid;
@end
@implementation NGAction
- (void)openGrid {
    if (!NGHost() || self.nav.topViewController != self.host || self.host.presentedViewController) return;
    [self.nav pushViewController:[NGGrid new] animated:YES];
}
@end

// Only the app-banner controller is hooked; no UIWindow or global UIView hooks.
static void NGAttach(UIViewController *banner) {
    if (!banner.view.window || !NGHost()) return;
    UINavigationController *nav = banner.navigationController;
    UIViewController *host = nav.topViewController;
    if (!nav || !host || [host isKindOfClass:NGGrid.class] || host.presentedViewController) return;
    BOOL contained = NO;
    for (UIViewController *p = banner; p; p = p.parentViewController) if (p == host) { contained = YES; break; }
    if (!contained) return;
    UINavigationItem *item = host.navigationItem;
    NSArray *existing = item.rightBarButtonItems ?: @[];
    for (UIBarButtonItem *button in existing) if (objc_getAssociatedObject(button, &NGButtonKey)) return;
    NGAction *target = [NGAction new]; target.nav = nav; target.host = host;
    UIBarButtonItem *button = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.grid.2x2"] style:UIBarButtonItemStylePlain target:target action:@selector(openGrid)];
    button.accessibilityLabel = @"App grid";
    objc_setAssociatedObject(button,&NGButtonKey,target,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    item.rightBarButtonItems = [existing arrayByAddingObject:button];
}
static void (*NGOriginalAppear)(id,SEL,BOOL);
static void (*NGOriginalLayout)(id,SEL);
static void NGAppear(id self,SEL cmd,BOOL animated) { NGOriginalAppear(self,cmd,animated); NGAttach(self); }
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
    NGOriginalAppear = (void(*)(id,SEL,BOOL))NGHook(cls,@selector(viewDidAppear:),(IMP)NGAppear);
    NGOriginalLayout = (void(*)(id,SEL))NGHook(cls,@selector(viewDidLayoutSubviews),(IMP)NGLayout);
    installed = YES;
    NSLog(@"[LCNativeGrid] Native banner hooks installed");
}
__attribute__((constructor)) static void NGStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NGInstall();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { NGInstall(); }];
    });
}
