#import <Cocoa/Cocoa.h>

@class MLConfigStore;
@class MLTaskbarHideStore;
@class MLRecentAppsStore;

@interface MLPrefsWindow : NSObject

- (instancetype)initWithConfigStore:(MLConfigStore *)config
                          hideStore:(MLTaskbarHideStore *)hideStore
                        recentStore:(MLRecentAppsStore *)recentStore;
- (void)show;

@end
