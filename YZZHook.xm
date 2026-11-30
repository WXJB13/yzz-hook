/*
 * 常驻版采集端（Theos / Logos），和原厂插件同模式：
 * 在拼多多 APP 进程内旁路复制商品详情响应，落地到队列目录，由 ipad_upload.sh 串行上报。
 * 只读，不改包、不重放、不补发请求；仅用户真实点开商品时命中。
 *
 * 编译安装（Mac 上装 Theos，或越狱机装 ondev）：
 *   Makefile:
 *     TARGET := iphone:clang:latest:15.0
 *     INSTALL_TARGET_PROCESSES = Pinduoduo
 *     include $(THEOS)/makefiles/common.mk
 *     TWEAK_NAME = YZZHook
 *     YZZHook_FILES = YZZHook.xm
 *     YZZHook_CFLAGS = -fobjc-arc
 *     include $(THEOS_MAKE_PATH)/tweak.mk
 *   control:
 *     Package: com.local.yzzhook
 *     Name: YZZHook
 *     Depends: mobilesubstrate, firmware (>= 15.0)
 *     Version: 1.0
 *     Architecture: iphoneos-arm64   (Rootless 用 iphoneos-arm64 对应源类型)
 *     Description: local goods detail capture
 *     Maintainer: local
 *     Author: local
 *     Section: Tweaks
 *   make package; make install   (或把 .deb 装进 Sileo)
 *
 * 队列目录：/var/mobile/Documents/yz_queue
 * 把 ipad_upload.sh 的 CACHE_DIR 改成这个路径即可复用现有上报器。
 */
#import <Foundation/Foundation.h>

static NSString * const kQueue = @"/var/mobile/Documents/yz_queue";
static const NSUInteger kMinSize = 20000;

/* 命中判据实测（2026-11-29，29 条真实数据）：
 *   顶层必有 goods + price；goods 内必有 goods_id + goods_name。
 *   价格不在 goods.min_group_price，而在顶层 price.min_group_price（单位分）。
 *   goods.short_name 是去掉【品牌】前缀的商品名，解析时用这个。 */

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
        [fm createDirectoryAtPath:kQueue
      withIntermediateDirectories:YES
                       attributes:nil
                            error:nil];
        NSString *path = [kQueue stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"%@.json", gid]];
        if ([fm fileExistsAtPath:path]) return result;

        NSString *tmp = [path stringByAppendingString:@".tmp"];
        [data writeToFile:tmp atomically:YES];
        [fm moveItemAtPath:tmp toPath:path error:nil];
        NSLog(@"[yz] HIT %@ %luB", gid, (unsigned long)data.length);
    } @catch (NSException *e) {
        NSLog(@"[yz] %@", e);
    }
    return result;
}

%end
