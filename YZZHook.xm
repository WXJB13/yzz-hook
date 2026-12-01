/*
 * 常驻版采集端（Theos / Logos）
 * 在拼多多进程内旁路复制商品详情响应，落地到队列目录，由电脑端解析入库。
 * 只读，不改包、不重放、不补发请求；仅用户真实点开商品时命中。
 *
 * v1.0-4 变更（针对「装了没反应」）：
 *   1) 双写：应用自身沙盒 tmp（一定可写）+ /var/mobile/Documents/yz_queue（越狱路径，可能被沙盒拦）
 *      —— 两边都写心跳，就能区分「dylib 没加载」和「加载了但沙盒不让写」
 *   2) 心跳文件名带 pid，方便确认是哪一次启动
 *   3) 队列同时落在两处，容器内的那份可用 SSH 直接拉走
 */
#import <Foundation/Foundation.h>
#import <unistd.h>

static NSString * const kJailQueue = @"/var/mobile/Documents/yz_queue";
static const NSUInteger kMinSize = 20000;

static NSString *yz_now(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:[NSDate date]];
}

/* 应用沙盒内的队列目录（一定可写） */
static NSString *yz_tmp_queue(void) {
    NSString *d = [NSTemporaryDirectory() stringByAppendingPathComponent:@"yz_queue"];
    [[NSFileManager defaultManager] createDirectoryAtPath:d
                             withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

/* 两个目录都写（容器内 + 越狱路径），返回第一个成功的路径 */
static NSString *yz_write(NSString *name, NSData *data) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *first = nil;
    for (NSString *dir in @[yz_tmp_queue(), kJailQueue]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *path = [dir stringByAppendingPathComponent:name];
        if ([data writeToFile:path atomically:YES]) {
            if (!first) first = path;
        }
    }
    return first;
}

static void yz_append(NSString *path, NSString *line) {
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    @try {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    } @catch (NSException *e) {}
    [fh closeFile];
}

/* 加载心跳：dylib 一旦被注入就会留下这个文件 */
%ctor {
    @try {
        NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"?";
        NSString *info = [NSString stringWithFormat:
                          @"loaded pid=%d time=%@ ver=1.0-4 bundle=%@ tmp=%@\n",
                          getpid(), yz_now(), bundle, yz_tmp_queue()];
        NSData *d = [info dataUsingEncoding:NSUTF8StringEncoding];
        NSString *p1 = yz_write([NSString stringWithFormat:@"_alive_%d.txt", getpid()], d);
        yz_write(@"_hook_alive.txt", d);
        NSLog(@"[yz] %@ -> %@", info, p1);
    } @catch (NSException *e) {
        NSLog(@"[yz] ctor %@", e);
    }
}

/* 命中判据（实测 29 条真实数据）：
 *   顶层必有 goods + price；goods 内必有 goods_id + goods_name。 */
%hook NSJSONSerialization

+ (id)JSONObjectWithData:(NSData *)data options:(NSUInteger)opt error:(NSError **)error {
    id result = %orig;
    @try {
        if (data.length < kMinSize) return result;
        if (![result isKindOfClass:[NSDictionary class]]) return result;
        NSDictionary *j = (NSDictionary *)result;
        NSDictionary *g = j[@"goods"];
        if (!j[@"price"] || !g[@"goods_id"] || !g[@"goods_name"]) return result;

        NSString *gid = [NSString stringWithFormat:@"%@", g[@"goods_id"]];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *exist = [yz_tmp_queue() stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"%@.json", gid]];
        if ([fm fileExistsAtPath:exist]) return result;

        NSString *p = yz_write([NSString stringWithFormat:@"%@.json", gid], data);
        if (p) {
            yz_append([yz_tmp_queue() stringByAppendingPathComponent:@"_hits.log"],
                      [NSString stringWithFormat:@"%@  %luB  %@  -> %@\n",
                       gid, (unsigned long)data.length, yz_now(), p]);
            NSLog(@"[yz] HIT %@ %luB -> %@", gid, (unsigned long)data.length, p);
        }
    } @catch (NSException *e) {
        NSLog(@"[yz] %@", e);
    }
    return result;
}

%end
