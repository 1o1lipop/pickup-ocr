#import <Foundation/Foundation.h>

@interface PickupItem : NSObject
@property (nonatomic, copy) NSString *code;
@property (nonatomic, assign) BOOL hidden;
@end

@interface PickupStore : NSObject
+ (instancetype)shared;
- (void)addCode:(NSString *)code;
- (NSArray<PickupItem *> *)visibleItems;
- (void)persist;
@end
