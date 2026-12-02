/*
 * 常驻版采集端（Theos / Logos）
 * 在拼多多进程内旁路复制商品响应，落地到队列目录，由电脑端解析入库。
 * 只读，不改包、不重放、不补发请求；仅用户真实浏览时命中。
 *
 * v1.0-4 变更（针对「装了没反应」）：
 *   1) 双写：应用自身沙盒 tmp（一定可写）+ /var/mobile/Documents/yz_queue（越狱路径，可能被沙盒拦）
 *      —— 两边都写心跳，就能区分「dylib 没加载」和「加载了但沙盒不让写」
 *   2) 心跳文件名带 pid，方便确认是哪一次启动
 *   3) 队列同时落在两处，容器内的那份可用 SSH 直接拉走
 *
 * v1.0-5 变更（针对「店铺横向列表切换采不到」）：
 *   1) 探针日志 _probe.log：所有 >=3KB 的 JSON 都记一行摘要
 *      （大小 / 顶层键数 / goods_id / 有无 price / sku 数 / 列表项数 / 前几个键）
 *      目的：看清「点店铺同款缩略图」到底触发了什么请求，不再靠猜
 *   2) 详情判定放宽：>=6KB（原来 20KB），且 goods.goods_id + goods.goods_name
 *      + (price 或 sku 或 sold_quantity) 三者有其一即可 —— 轻量详情也能进
 *   3) 列表型响应也存下来：数组里 >=2 个带 goods_id 的对象，
 *      存成 _list_<项数>_<首个goods_id>.json，供电脑端分析店铺列表结构
 *      （店铺页一次能带十几款，比一个个点省事得多）
 *
 * v1.0-6 变更（同一链接要能反复采集，才能看出销量变化）：
 *   文件名从 <gid>.json 改成 <gid>_<yyyymmdd>.json。
 *   v1.0-5 是按 gid 命名，文件一旦存在就永远跳过 —— 一个链接采过一次，
 *   这辈子都不会再采第二次，销量/销售额永远停在第一次的数字。
 *   改成带日期后：同一天内点多次仍然只写一份（防重复），
 *   换一天再点就会写新文件，电脑端按日期存快照，就能算出这一周卖了多少。
 */
#import <Foundation/Foundation.h>
#import <unistd.h>

static NSString * const kJailQueue = @"/var/mobile/Documents/yz_queue";
static const NSUInteger kDetailMin = 6000;    /* 详情：v1.0-5 从 20000 放宽到 6000 */
static const NSUInteger kProbeMin  = 3000;    /* 探针：>=3KB 的 JSON 都记一行 */

static NSString *yz_now(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:[NSDate date]];
}

/* 当天日期 yyyymmdd，用于队列文件名 —— 同一天防重复，跨天可重采 */
static NSString *yz_day(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.dateFormat = @"yyyyMMdd";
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

/* 在字典里找「商品列表」：元素带 goods_id 的数组，取项数最多的那个。
 * 只看两层（顶层数组 + 顶层字典里的数组），够覆盖 {"result":{"goods_list":[...]}} 这种包装。 */
static NSArray *yz_goods_array(NSDictionary *j, NSUInteger *outN) {
    NSArray *best = nil;
    NSUInteger bestN = 0;
    NSMutableArray *cands = [NSMutableArray array];
    for (id v in [j allValues]) {
        if ([v isKindOfClass:[NSArray class]]) {
            [cands addObject:v];
        } else if ([v isKindOfClass:[NSDictionary class]]) {
            for (id v2 in [(NSDictionary *)v allValues]) {
                if ([v2 isKindOfClass:[NSArray class]]) [cands addObject:v2];
            }
        }
    }
    for (NSArray *a in cands) {
        NSUInteger n = 0;
        for (id it in a) {
            if ([it isKindOfClass:[NSDictionary class]] &&
                [(NSDictionary *)it objectForKey:@"goods_id"]) n++;
        }
        if (n >= 2 && n > bestN) { bestN = n; best = a; }
    }
    if (outN) *outN = bestN;
    return best;
}

/* 探针：一行摘要，不存原始数据。进程内最多记 3000 行，防止无限增长 */
static void yz_probe(NSUInteger len, NSDictionary *j, NSString *gid, NSUInteger arrN) {
    static NSUInteger writes = 0;
    if (writes > 3000) return;
    writes++;
    NSArray *keys = [[j allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger k = MIN((NSUInteger)6, keys.count);
    NSString *head = k ? [[keys subarrayWithRange:NSMakeRange(0, k)] componentsJoinedByString:@","] : @"";
    NSInteger skuN = [j[@"sku"] isKindOfClass:[NSArray class]] ? (NSInteger)[(NSArray *)j[@"sku"] count] : -1;
    NSString *line = [NSString stringWithFormat:
                      @"%@  %7luB  keys=%lu  gid=%@  price=%d  sku=%ld  list=%lu  [%@]\n",
                      yz_now(), (unsigned long)len, (unsigned long)keys.count, gid,
                      j[@"price"] ? 1 : 0, (long)skuN, (unsigned long)arrN, head];
    yz_append([yz_tmp_queue() stringByAppendingPathComponent:@"_probe.log"], line);
    yz_append([kJailQueue stringByAppendingPathComponent:@"_probe.log"], line);
}

/* 加载心跳：dylib 一旦被注入就会留下这个文件 */
%ctor {
    @try {
        NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"?";
        NSString *info = [NSString stringWithFormat:
                          @"loaded pid=%d time=%@ ver=1.0-6 bundle=%@ tmp=%@\n",
                          getpid(), yz_now(), bundle, yz_tmp_queue()];
        NSData *d = [info dataUsingEncoding:NSUTF8StringEncoding];
        NSString *p1 = yz_write([NSString stringWithFormat:@"_alive_%d.txt", getpid()], d);
        yz_write(@"_hook_alive.txt", d);
        NSLog(@"[yz] %@ -> %@", info, p1);
    } @catch (NSException *e) {
        NSLog(@"[yz] ctor %@", e);
    }
}

%hook NSJSONSerialization

+ (id)JSONObjectWithData:(NSData *)data options:(NSUInteger)opt error:(NSError **)error {
    id result = %orig;
    @try {
        if (data.length < kProbeMin) return result;
        if (![result isKindOfClass:[NSDictionary class]]) return result;
        NSDictionary *j = (NSDictionary *)result;
        NSDictionary *g = [j[@"goods"] isKindOfClass:[NSDictionary class]] ? j[@"goods"] : nil;
        NSFileManager *fm = [NSFileManager defaultManager];

        /* ---------- 1. 探针：所有 >=3KB 的 JSON 都留一行摘要 ---------- */
        NSUInteger arrN = 0;
        NSArray *arr = yz_goods_array(j, &arrN);
        NSString *gid = g[@"goods_id"] ? [NSString stringWithFormat:@"%@", g[@"goods_id"]] : @"-";
        yz_probe(data.length, j, gid, arrN);

        /* ---------- 2. 详情：放宽到 6KB，price / sku / sold_quantity 有其一即可 ---------- */
        BOOL hasPrice = (j[@"price"] != nil) || (g[@"sold_quantity"] != nil);
        NSInteger skuN = [j[@"sku"] isKindOfClass:[NSArray class]] ? (NSInteger)[(NSArray *)j[@"sku"] count] : 0;
        if (g && g[@"goods_id"] && g[@"goods_name"] &&
            (hasPrice || skuN > 0) && data.length >= kDetailMin) {

            /* v1.0-6：文件名带日期，同一天只写一次，换一天能重采。
               这样同一链接每周采一轮，电脑端就有多天快照可比销量变化。 */
            NSString *fname = [NSString stringWithFormat:@"%@_%@.json", gid, yz_day()];
            NSString *exist = [yz_tmp_queue() stringByAppendingPathComponent:fname];
            if ([fm fileExistsAtPath:exist]) return result;

            NSString *p = yz_write(fname, data);
            if (p) {
                yz_append([yz_tmp_queue() stringByAppendingPathComponent:@"_hits.log"],
                          [NSString stringWithFormat:@"%@  detail  %luB  %@  -> %@\n",
                           gid, (unsigned long)data.length, yz_now(), p]);
                NSLog(@"[yz] HIT detail %@ %luB -> %@", gid, (unsigned long)data.length, p);
            }
            return result;
        }

        /* ---------- 3. 列表：数组里 >=2 个带 goods_id 的对象 ---------- */
        if (arr && arrN >= 2 && data.length >= kDetailMin) {
            NSDictionary *first = nil;
            for (id it in arr) {
                if ([it isKindOfClass:[NSDictionary class]] && [(NSDictionary *)it objectForKey:@"goods_id"]) {
                    first = (NSDictionary *)it;
                    break;
                }
            }
            NSString *fg = first ? [NSString stringWithFormat:@"%@", first[@"goods_id"]] : @"0";
            NSString *name = [NSString stringWithFormat:@"_list_%lu_%@.json",
                              (unsigned long)arrN, fg];
            NSString *exist = [yz_tmp_queue() stringByAppendingPathComponent:name];
            if ([fm fileExistsAtPath:exist]) return result;

            NSString *p = yz_write(name, data);
            if (p) {
                yz_append([yz_tmp_queue() stringByAppendingPathComponent:@"_hits.log"],
                          [NSString stringWithFormat:@"list(%lu)  %luB  %@  -> %@\n",
                           (unsigned long)arrN, (unsigned long)data.length, yz_now(), p]);
                NSLog(@"[yz] HIT list %lu %luB -> %@", (unsigned long)arrN,
                      (unsigned long)data.length, p);
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[yz] %@", e);
    }
    return result;
}

%end
