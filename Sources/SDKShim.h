// Minimal Apple ABI declarations for cross-compiling the experimental build
// on Linux. Official builds use the actual iPhoneOS SDK instead.
#pragma once
typedef signed char BOOL;
#undef BOOL
// arm64 Apple targets encode Objective-C BOOL as C bool.
typedef _Bool NGAppleBool;
#define BOOL NGAppleBool
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define nil ((id)0)
#define Nil ((Class)0)
#define NULL ((void*)0)
typedef long NSInteger; typedef unsigned long NSUInteger; typedef double CGFloat;
typedef NSInteger NSComparisonResult;
#define NSOrderedAscending (-1)
#define NSNumericSearch 64UL
#define NSDocumentDirectory 9UL
#define NSUserDomainMask 1UL
#define NSDirectoryEnumerationSkipsHiddenFiles 4UL
#define UIViewContentModeScaleAspectFit 1
#define NSTextAlignmentCenter 1
#define UIAccessibilityTraitButton 1ULL
#define UISearchBarStyleMinimal 2
#define UIScrollViewKeyboardDismissModeOnDrag 1
#define UIBarButtonItemStylePlain 0
#define UIBarButtonSystemItemRefresh 13
#define UIAlertControllerStyleAlert 1
#define UIAlertActionStyleCancel 1
#define OBJC_ASSOCIATION_RETAIN_NONATOMIC 1

typedef struct { CGFloat x,y; } CGPoint;
typedef struct { CGFloat width,height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
typedef struct { CGFloat top,left,bottom,right; } UIEdgeInsets;
static inline CGRect CGRectMake(CGFloat x,CGFloat y,CGFloat w,CGFloat h){return (CGRect){{x,y},{w,h}};}
static inline CGSize CGSizeMake(CGFloat w,CGFloat h){return (CGSize){w,h};}
#define CGRectZero ((CGRect){{0,0},{0,0}})
typedef struct objc_method *Method; typedef id (*IMP)(id,SEL,...);
extern void objc_msgSend(void); extern Method class_getInstanceMethod(Class,SEL); extern IMP method_getImplementation(Method); extern const char *method_getTypeEncoding(Method); extern BOOL class_addMethod(Class,SEL,IMP,const char*); extern IMP method_setImplementation(Method,IMP); extern id objc_getAssociatedObject(id,const void*); extern void objc_setAssociatedObject(id,const void*,id,NSUInteger);
@class NSString, NSArray, NSDictionary, NSURL, NSNotification, NSOperationQueue, UIViewController, UINavigationController, UIWindow, UIImage, UIColor, CALayer, UINavigationItem, UIBarButtonItem, UICollectionViewLayout, UICollectionViewCell, NSIndexPath, UICollectionView, UISearchBar;
extern SEL NSSelectorFromString(NSString*); extern Class NSClassFromString(NSString*); extern void NSLog(NSString*,...);
struct dispatch_queue_s; typedef struct dispatch_queue_s *dispatch_queue_t;
extern struct dispatch_queue_s _dispatch_main_q;
#define dispatch_get_main_queue() (&_dispatch_main_q)
extern void dispatch_async(dispatch_queue_t,void(^)(void));
__attribute__((objc_root_class)) @interface NSObject
+ (instancetype)new; + (instancetype)alloc; + (Class)class; + (BOOL)isSubclassOfClass:(Class)c; + (BOOL)respondsToSelector:(SEL)s;
- (instancetype)init; - (BOOL)respondsToSelector:(SEL)s; - (BOOL)isKindOfClass:(Class)c; - (Class)class;
@end
@interface NSString : NSObject
@property(readonly) NSUInteger length; @property(readonly) NSString *stringByDeletingPathExtension;
- (NSComparisonResult)compare:(NSString*)s options:(NSUInteger)o;
- (BOOL)isEqualToString:(NSString*)s; - (NSComparisonResult)localizedStandardCompare:(NSString*)s; - (BOOL)localizedCaseInsensitiveContainsString:(NSString*)s; - (NSString*)stringByAppendingString:(NSString*)s;
- (BOOL)boolValue; - (NSInteger)integerValue;
@end
@interface NSNumber : NSObject
+ (NSNumber*)numberWithInteger:(NSInteger)v; - (NSInteger)integerValue; - (BOOL)boolValue;
@end
@interface NSArray<__covariant ObjectType> : NSObject
@property(readonly) NSUInteger count; @property(readonly) ObjectType firstObject;
+ (instancetype)arrayWithObjects:(const id[])objects count:(NSUInteger)cnt;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)i; - (NSArray*)arrayByAddingObject:(id)o;
- (NSUInteger)countByEnumeratingWithState:(void*)s objects:(id __unsafe_unretained [])b count:(NSUInteger)c;
@end
@interface NSMutableArray<ObjectType> : NSArray<ObjectType>
- (void)addObject:(ObjectType)obj; - (void)sortUsingComparator:(NSComparisonResult (^)(ObjectType,ObjectType))cmp;
@end
@interface NSDictionary<__covariant KeyType,__covariant ObjectType> : NSObject
+ (instancetype)dictionaryWithContentsOfURL:(NSURL*)url;
+ (instancetype)dictionaryWithObjects:(const id[])objects forKeys:(const id[])keys count:(NSUInteger)cnt;
- (ObjectType)objectForKeyedSubscript:(KeyType)key;
@end
@interface NSMutableDictionary<KeyType,ObjectType> : NSDictionary<KeyType,ObjectType>
- (void)setObject:(ObjectType)obj forKeyedSubscript:(KeyType)key;
@end
@interface NSMutableSet : NSObject
- (BOOL)containsObject:(id)obj; - (void)addObject:(id)obj;
@end
@interface NSURL : NSObject
@property(readonly) NSString *path, *pathExtension, *lastPathComponent; @property(readonly) NSURL *URLByResolvingSymlinksInPath;
- (NSURL*)URLByAppendingPathComponent:(NSString*)s;
@end
@interface NSURLQueryItem : NSObject
+ (instancetype)queryItemWithName:(NSString*)name value:(NSString*)value;
@end
@interface NSURLComponents : NSObject
@property(copy) NSString *scheme,*host; @property(copy) NSArray *queryItems; @property(readonly) NSURL *URL;
@end
@interface NSBundle : NSObject
@property(readonly) NSDictionary *infoDictionary;
@end
@interface NSUserDefaults : NSObject
+ (instancetype)standardUserDefaults; - (NSInteger)integerForKey:(NSString*)key; - (void)setInteger:(NSInteger)v forKey:(NSString*)key;
@end
@interface NSFileManager : NSObject
+ (instancetype)defaultManager;
- (NSArray<NSURL*>*)URLsForDirectory:(NSUInteger)d inDomains:(NSUInteger)mask;
- (NSArray<NSURL*>*)contentsOfDirectoryAtURL:(NSURL*)u includingPropertiesForKeys:(NSArray*)keys options:(NSUInteger)o error:(id*)err;
@end
@interface NSCache : NSObject
@property NSUInteger countLimit;
- (id)objectForKey:(id)key; - (void)setObject:(id)obj forKey:(id)key; - (void)removeAllObjects;
@end
@interface NSException : NSObject @end
@interface NSIndexPath : NSObject
@property(readonly) NSInteger item;
@end
@interface NSOperationQueue : NSObject
+ (instancetype)mainQueue;
@end
@interface NSNotification : NSObject @end
@interface NSNotificationCenter : NSObject
+ (instancetype)defaultCenter;
- (id)addObserverForName:(NSString*)name object:(id)obj queue:(NSOperationQueue*)queue usingBlock:(void(^)(NSNotification*))block;
@end
extern NSString *const UIApplicationDidBecomeActiveNotification;
@interface UIColor : NSObject
+ (instancetype)secondarySystemBackgroundColor; + (instancetype)systemBackgroundColor; + (instancetype)labelColor; + (instancetype)secondaryLabelColor;
@end
@interface UIImage : NSObject
+ (instancetype)systemImageNamed:(NSString*)name; + (instancetype)imageWithContentsOfFile:(NSString*)path;
@end
@interface UIFont : NSObject
+ (instancetype)systemFontOfSize:(CGFloat)size;
@end
@interface CALayer : NSObject
@property CGFloat cornerRadius;
@end
@interface UIView : NSObject
- (instancetype)initWithFrame:(CGRect)frame;
@property CGRect frame,bounds; @property(readonly) UIEdgeInsets safeAreaInsets; @property(readonly) CALayer *layer;
@property NSInteger contentMode; @property BOOL clipsToBounds,hidden,isAccessibilityElement; @property CGFloat alpha;
@property(strong) UIColor *backgroundColor; @property(copy) NSString *accessibilityLabel; @property unsigned long long accessibilityTraits;
@property(readonly) UIWindow *window;
- (void)addSubview:(UIView*)v; - (void)layoutSubviews; - (BOOL)endEditing:(BOOL)force;
@end
@interface UIImageView : UIView
@property(strong) UIImage *image;
@end
@interface UILabel : UIView
@property(strong) UIFont *font; @property(strong) UIColor *textColor; @property(copy) NSString *text;
@property NSInteger textAlignment,numberOfLines; @property BOOL adjustsFontSizeToFitWidth; @property CGFloat minimumScaleFactor;
@end
@interface UICollectionViewCell : UIView
@property(readonly) UIView *contentView; - (void)setHighlighted:(BOOL)h;
@end
@protocol UICollectionViewDataSource @end
@protocol UICollectionViewDelegateFlowLayout @end
@protocol UISearchBarDelegate @end
@interface UICollectionViewLayout : NSObject
- (void)invalidateLayout;
@end
@interface UICollectionViewFlowLayout : UICollectionViewLayout
@property CGFloat minimumInteritemSpacing,minimumLineSpacing;
@end
@interface UICollectionView : UIView
- (instancetype)initWithFrame:(CGRect)r collectionViewLayout:(UICollectionViewLayout*)l;
@property BOOL alwaysBounceVertical; @property NSInteger keyboardDismissMode; @property(weak) id dataSource,delegate;
@property(readonly) UICollectionViewLayout *collectionViewLayout;
- (void)registerClass:(Class)c forCellWithReuseIdentifier:(NSString*)s; - (void)reloadData;
- (UICollectionViewCell*)dequeueReusableCellWithReuseIdentifier:(NSString*)s forIndexPath:(NSIndexPath*)p;
- (void)deselectItemAtIndexPath:(NSIndexPath*)p animated:(BOOL)b;
@end
@interface UISearchBar : UIView
@property(copy) NSString *placeholder,*text; @property(weak) id delegate; @property NSInteger searchBarStyle;
@end
@interface UIBarButtonItem : NSObject
- (instancetype)initWithImage:(UIImage*)im style:(NSInteger)style target:(id)t action:(SEL)a;
- (instancetype)initWithBarButtonSystemItem:(NSInteger)item target:(id)t action:(SEL)a;
@property(copy) NSString *accessibilityLabel;
@end
@interface UINavigationItem : NSObject
@property(copy) NSArray<UIBarButtonItem*> *rightBarButtonItems;
@end
@interface UIViewController : NSObject
@property(copy) NSString *title; @property(strong) UIView *view; @property(readonly) UINavigationItem *navigationItem;
@property(readonly) UINavigationController *navigationController; @property(readonly) UIViewController *parentViewController,*presentedViewController;
- (void)viewDidLoad; - (void)viewWillAppear:(BOOL)a; - (void)viewDidAppear:(BOOL)a; - (void)viewDidLayoutSubviews;
- (void)presentViewController:(UIViewController*)vc animated:(BOOL)a completion:(void(^)(void))c;
@end
@interface UINavigationController : UIViewController
@property(readonly) UIViewController *topViewController; @property(readonly) NSArray<UIViewController*> *viewControllers;
- (void)pushViewController:(UIViewController*)vc animated:(BOOL)a; - (UIViewController*)popViewControllerAnimated:(BOOL)a;
@end
@interface UIAlertAction : NSObject
+ (instancetype)actionWithTitle:(NSString*)s style:(NSInteger)style handler:(void(^)(UIAlertAction*))handler;
@end
@interface UIAlertController : UIViewController
+ (instancetype)alertControllerWithTitle:(NSString*)t message:(NSString*)m preferredStyle:(NSInteger)s;
- (void)addAction:(UIAlertAction*)a;
@end
@interface UIApplication : NSObject
+ (instancetype)sharedApplication;
- (void)openURL:(NSURL*)url options:(NSDictionary*)opts completionHandler:(void(^)(BOOL))handler;
@end
