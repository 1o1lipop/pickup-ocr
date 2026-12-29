#import "PickupStore.h"

@implementation PickupItem
@end

@implementation PickupStore
+ (instancetype)shared {
    static PickupStore *s; static dispatch_once_t t;
    dispatch_once(&t, ^{ s = [self new]; });
    return s;
}
- (NSMutableArray *)all {
    NSArray *raw = [[NSUserDefaults standardUserDefaults] arrayForKey:@"PickupItems"];
    NSMutableArray *arr = [NSMutableArray array];
    for (NSDictionary *d in raw) {
        PickupItem *it = [PickupItem new];
        it.code = d[@"code"]; it.hidden = [d[@"hidden"] boolValue];
        [arr addObject:it];
    }
    return arr;
}
- (void)addCode:(NSString *)code {
    NSMutableArray *arr = [self all];
    for (PickupItem *it in arr) if ([it.code isEqualToString:code]) return;
    PickupItem *it = [PickupItem new]; it.code = code; it.hidden = NO;
    [arr addObject:it]; [self save:arr];
}
- (NSArray<PickupItem *> *)visibleItems {
    return [[self all] filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(PickupItem *it, NSDictionary *b){
            return !it.hidden;
        }]];
}
- (void)persist { [self save:[self all]]; }
- (void)save:(NSArray *)arr {
    NSMutableArray *out = [NSMutableArray array];
    for (PickupItem *it in arr) [out addObject:@{@"code":it.code, @"hidden":@(it.hidden)}];
    [[NSUserDefaults standardUserDefaults] setObject:out forKey:@"PickupItems"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
@end
