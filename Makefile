export TARGET := iphone:clang:latest:15.0
export ARCHS := arm64 arm64e

# 关键两行：Dopamine 是 rootless 越狱，包必须按 rootless 打（装到 /var/jb），
# 且 data.tar 必须用 gzip —— iOS 的 dpkg 不认 lzma，会直接装失败。
export THEOS_PACKAGE_SCHEME := rootless
export THEOS_PACKAGE_COMPRESSION := gzip

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YZZHook
YZZHook_FILES = YZZHook.xm
YZZHook_CFLAGS = -fobjc-arc -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Pinduoduo || true"
