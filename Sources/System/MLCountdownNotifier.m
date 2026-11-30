#import "MLCountdownNotifier.h"

#import "MLCountdownFormatter.h"
#import "MLCountdownStore.h"
#import "MLStrings.h"

#import <UserNotifications/UserNotifications.h>

@interface MLCountdownNotifier ()
@property (nonatomic, weak) MLCountdownStore *store;
@property (nonatomic, assign) BOOL authRequested;
@end

@implementation MLCountdownNotifier

- (instancetype)initWithStore:(MLCountdownStore *)store {
    self = [super init];
    if (self) {
        _store = store;
    }
    return self;
}

- (void)requestAuthorizationIfNeeded {
    if (self.authRequested) {
        return;
    }
    self.authRequested = YES;
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                          completionHandler:^(BOOL granted, NSError *_Nullable error) {
                              if (error) {
                                  NSLog(@"[MeoLaunch] countdown notify auth error: %@", error);
                              } else {
                                  NSLog(@"[MeoLaunch] countdown notify auth granted=%d", granted);
                              }
                          }];
}

- (void)notifyItem:(MLCountdownItem *)item occurrenceDueAt:(NSDate *)occurrenceDueAt {
    if (!item || !occurrenceDueAt || item.itemId.length == 0) {
        return;
    }

    BOOL already = item.lastNotifiedDueAt &&
                   fabs(item.lastNotifiedDueAt.timeIntervalSince1970 -
                        occurrenceDueAt.timeIntervalSince1970) < 0.5;
    if (already) {
        return;
    }

    [self requestAuthorizationIfNeeded];

    NSString *title = item.title.length > 0 ? item.title : [MLStrings t:@"countdown.notify.fallback_title"];
    NSString *body = [MLCountdownFormatter dueTooltipForItem:item];
    if ([item.repeatRule isEqualToString:MLCountdownRepeatNone]) {
        body = [MLStrings t:@"countdown.notify.expired_body"];
    }

    UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
    content.title = title;
    content.body = body;
    content.sound = [UNNotificationSound defaultSound];

    NSString *ident = [NSString stringWithFormat:@"countdown.%@.%lld",
                                                 item.itemId,
                                                 (long long)(occurrenceDueAt.timeIntervalSince1970 * 1000)];
    UNNotificationRequest *req =
        [UNNotificationRequest requestWithIdentifier:ident content:content trigger:nil];

    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center addNotificationRequest:req
             withCompletionHandler:^(NSError *_Nullable error) {
                 if (error) {
                     NSLog(@"[MeoLaunch] countdown notify post failed: %@", error);
                 }
             }];

    /* Persist even if auth denied so we do not spam attempts every minute. */
    MLCountdownItem *latest = [self.store itemWithId:item.itemId];
    if (!latest) {
        return;
    }
    MLCountdownItem *updated = [latest copy];
    updated.lastNotifiedDueAt = occurrenceDueAt;
    /* Avoid menubar-cap failure: lastNotifiedDueAt-only change should always succeed. */
    if (![self.store updateItem:updated]) {
        NSLog(@"[MeoLaunch] countdown failed to persist lastNotifiedDueAt");
    }
}

@end
