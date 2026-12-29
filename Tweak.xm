#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <fcntl.h>
#import "Shared/PickupStore.h"

@interface PickupOverlayVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UIButton *ball;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSArray<PickupItem *> *items;
@property (nonatomic, strong) dispatch_source_t dcimSource;
@property (nonatomic, copy) NSString *lastPath;
@end

@implementation PickupOverlayVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    self.ball = [UIButton buttonWithType:UIButtonTypeCustom];
    self.ball.frame = CGRectMake(0, 0, 56, 56);
    self.ball.layer.cornerRadius = 28;
    self.ball.backgroundColor = [UIColor colorWithRed:0.9 green:0.2 blue:0.2 alpha:0.9];
    [self.ball setTitle:@"取" forState:UIControlStateNormal];
    [self.ball addTarget:self action:@selector(onTapBall) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.ball];

    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.hidden = YES;
    self.table.layer.cornerRadius = 12;
    self.table.clipsToBounds = YES;
    [self.view addSubview:self.table];

    [self startDCIMWatch];
    [self reload];
}

- (void)startDCIMWatch {
    NSString *dcim = @"/var/mobile/Media/DCIM";
    int fd = open(dcim.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) return;
    self.dcimSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd,
        DISPATCH_VNODE_WRITE, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(self.dcimSource, ^{
        [weakSelf scanLatestScreenshot];
    });
    dispatch_resume(self.dcimSource);
}

- (void)scanLatestScreenshot {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *dcimURL = [NSURL fileURLWithPath:@"/var/mobile/Media/DCIM"];
    NSDirectoryEnumerator *en = [fm enumeratorAtURL:dcimURL
        includingPropertiesForKeys:@[NSURLContentModificationDateKey]
        options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSURL *latest = nil; NSDate *latestDate = nil;
    for (NSURL *url in en) {
        if (![url.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
        NSDate *d = [url resourceValuesForKeys:@[NSURLContentModificationDateKey] error:nil]
                        [NSURLContentModificationDateKey];
        if (!latestDate || [d compare:latestDate] == NSOrderedDescending) {
            latest = url; latestDate = d;
        }
    }
    if (!latest) return;
    if (self.lastPath && [latest.path isEqualToString:self.lastPath]) return;
    self.lastPath = latest.path;

    [self ocrImageAtPath:latest.path];
}

- (void)ocrImageAtPath:(NSString *)path {
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img) return;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc]
        initWithCGImage:img.CGImage options:@{}];
    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:
        ^(VNRequest *request, NSError *error) {
            NSMutableArray *candidates = [NSMutableArray array];
            for (VNRecognizedTextObservation *obs in request.results) {
                VNRecognizedText *top = [[obs topCandidates:1] firstObject];
                if (!top) continue;
                NSString *code = [self extractPickupCode:top.string];
                if (code && ![candidates containsObject:code]) [candidates addObject:code];
            }
            if (candidates.count == 0) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                UIAlertController *ac = [UIAlertController
                    alertControllerWithTitle:@"识别到取件码"
                    message:[candidates componentsJoinedByString:@"\n"]
                    preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"全部写入"
                    style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        for (NSString *c in candidates) [[PickupStore shared] addCode:c];
                        [self reload];
                    }]];
                [ac addAction:[UIAlertAction actionWithTitle:@"取消"
                    style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            });
        }];
    req.recognitionLanguages = @[@"zh-Hans", @"en-US"];
    req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    req.usesLanguageCorrection = YES;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        [handler performRequests:@[req] error:nil];
    });
}

- (NSString *)extractPickupCode:(NSString *)raw {
    if (raw.length == 0) return nil;
    NSString *line = [raw stringByReplacingOccurrencesOfString:@"—" withString:@"-"];
    line = [line stringByReplacingOccurrencesOfString:@"–" withString:@"-"];
    line = [line stringByReplacingOccurrencesOfString:@"‐" withString:@"-"];
    line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

    NSArray *anchors = @[@"取件码", @"取货码", @"凭取件码"];
    for (NSString *a in anchors) {
        NSRange r = [line rangeOfString:a];
        if (r.location != NSNotFound) {
            NSString *tail = [line substringFromIndex:r.location + r.length];
            tail = [tail stringByTrimmingCharactersInSet:
                    [NSCharacterSet characterSetWithCharactersInString:@" ：:"]];
            if ([self matchesCode:tail]) return tail;
        }
    }
    return [self matchesCode:line] ? line : nil;
}

- (BOOL)matchesCode:(NSString *)s {
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"^[A-Za-z0-9]{1,4}(-[A-Za-z0-9]{1,6}){1,3}$"
        options:0 error:nil];
    return [re firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
}

- (void)reload {
    self.items = [[PickupStore shared] visibleItems];
    [self.table reloadData];
    [self.ball setTitle:[NSString stringWithFormat:@"取(%lu)",
        (unsigned long)self.items.count] forState:UIControlStateNormal];
}

- (void)onTapBall {
    self.table.hidden = !self.table.hidden;
    if (!self.table.hidden) {
        CGFloat h = MIN(self.items.count * 48 + 16, 400);
        self.table.frame = CGRectMake(20, 120, 280, h);
        [self reload];
    }
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"c"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
        reuseIdentifier:@"c"];
    PickupItem *item = self.items[ip.row];
    cell.textLabel.text = item.code;

    UIButton *chk = [UIButton buttonWithType:UIButtonTypeSystem];
    chk.frame = CGRectMake(0, 0, 36, 36);
    [chk setTitle:item.hidden ? @"○" : @"●" forState:UIControlStateNormal];
    chk.tag = ip.row;
    [chk addTarget:self action:@selector(onToggleHide:)
        forControlEvents:UIControlEventTouchUpInside];
    cell.accessoryView = chk;
    return cell;
}

- (void)onToggleHide:(UIButton *)sender {
    PickupItem *item = self.items[sender.tag];
    item.hidden = !item.hidden;
    [[PickupStore shared] persist];
    [self reload];
}
@end

%ctor {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        UIWindow *win = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        win.windowLevel = UIWindowLevelStatusBar + 1;
        win.backgroundColor = UIColor.clearColor;
        win.rootViewController = [PickupOverlayVC new];
        win.hidden = NO;
    });
}
