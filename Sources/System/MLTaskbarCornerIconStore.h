#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const MLTaskbarCornerIconsDidChangeNotification;

FOUNDATION_EXPORT const NSUInteger MLTaskbarCornerIconMaxCount; /* 8 */

typedef NS_ENUM(NSInteger, MLTaskbarCornerIconClickMode) {
    MLTaskbarCornerIconClickActivateAndKey = 0,
    MLTaskbarCornerIconClickKeyOnly = 1,
};

@interface MLTaskbarCornerIcon : NSObject <NSCopying>

@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *appPath;
@property (nonatomic, assign) NSInteger keyCode;
@property (nonatomic, assign) BOOL command;
@property (nonatomic, assign) BOOL option;
@property (nonatomic, assign) BOOL control;
@property (nonatomic, assign) BOOL shift;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, assign) MLTaskbarCornerIconClickMode clickMode;

+ (instancetype)iconWithAppPath:(NSString *)appPath
                        keyCode:(NSInteger)keyCode
                        command:(BOOL)command
                         option:(BOOL)option
                        control:(BOOL)control
                          shift:(BOOL)shift
                      clickMode:(MLTaskbarCornerIconClickMode)clickMode;

- (nullable NSDictionary *)JSONDictionary;
+ (nullable instancetype)iconFromJSONDictionary:(NSDictionary *)dict;

/** Display name from app bundle / path last component. */
- (NSString *)displayName;

@end

@interface MLTaskbarCornerIconStore : NSObject

@property (nonatomic, copy, readonly) NSArray<MLTaskbarCornerIcon *> *icons;
/** Visible icons only, same order as store. */
@property (nonatomic, copy, readonly) NSArray<MLTaskbarCornerIcon *> *visibleIcons;

+ (NSURL *)cornerIconsFileURL;

- (instancetype)init;

- (BOOL)loadFromDisk;
- (BOOL)saveToDisk;
- (void)scheduleSave;

- (nullable MLTaskbarCornerIcon *)iconWithId:(NSString *)itemId;

/** Insert copy; assigns id if missing. NO if at cap or invalid. */
- (BOOL)addIcon:(MLTaskbarCornerIcon *)icon;

- (BOOL)updateIcon:(MLTaskbarCornerIcon *)icon;
- (BOOL)removeIconWithId:(NSString *)itemId;
- (BOOL)setVisible:(BOOL)visible forIconId:(NSString *)itemId;

@end

NS_ASSUME_NONNULL_END
