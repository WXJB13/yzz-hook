/*
 * 常驻版采集端（Theos / Logos），和原厂插件同模式：
 * 在拼多多 APP 进程内旁路复制商品详情响应，落地到队列目录，由电脑端接收端解析入库。
 * 只读，不改包、不重放、不补发请求；仅用户真实点开商品时命中。
 *
 * v1.0-3 变更：
 *   1) 加载即在队列目录写 _hook_alive.txt —— 一眼判断 tweak 是否真的注入进拼多多进程
 *   2) 每次命中追加 _hits.log —— 不用 ls 也能看抓到几条、什么时候抓的
 *   3) 目录在加载时就建好，不再等第一次命中
 *
 * 队列目录：/var/mobile/Documents/yz_queue
 */
#import <Foundation/Foundation.h>
#import <unistd.h>

static NSString * const kQueue = @"/var/mobile/Documents/yz_queue";
static NSString * const kAlive = @"/var/mobile/Documents/yz_queue/_hook_alive.txt";
static NSString * const kHits  = @"/var/mobile/Documents/yz_queue/_hits.log";
static const NSUInteger kMinSize = 20000;

static NSString *yz_now(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:[NSDate date]];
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
    } @catch (NSException *e) {
    }
    [fh closeFile];
}

/* 加载心跳：只要这个文件出现，就说明 dylib 已经被注入进当前进程 */
%ctor {
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:kQueue withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *info = [NSString stringWithFormat:
                          @"loaded pid=%d time=%@ ver=1.0-3 bundle=%@\n",
                          getpid(), yz_now(),
                          [[NSBundle mainBundle] bundleIdentifier] ?: @"?"];
        [info writeToFile:kAlive atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSLog(@"[yz] %@", info);
    } @catch (NSException *e) {
        NSLog(@"[yz] ctor %@", e);
    }
}

/* 命中判据（实测 2026-11-29，29 条真实数据）：
 *   顶层必有 goods + price；goods 内必有 goods_id + goods_name。
 *   价格在顶层 price.min_group_price（单位分）。
 *   goods.short_name 是去掉【品牌】前缀的商品名。 */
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
        [fm createDirectoryAtPath:kQueue withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *path = [kQueue stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"%@.json", gid]];
        if ([fm fileExistsAtPath:path]) return result;

        NSString *tmp = [path stringByAppendingString:@".tmp"];
        [data writeToFile:tmp atomically:YES];
        [fm moveItemAtPath:tmp toPath:path error:nil];
        yz_append(kHits, [NSString stringWithFormat:@"%@  %luB  %@\n",
                          gid, (unsigned long)data.length, yz_now()]);
        NSLog(@"[yz] HIT %@ %luB", gid, (unsigned long)data.length);
    } @catch (NSException *e) {
        NSLog(@"[yz] %@", e);
    }
    return result;
}

%end
