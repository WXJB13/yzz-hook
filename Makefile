export TARGET := iphone:clang:latest:15.0
export ARCHS := arm64 arm64e

# Dopamine 是无根越狱：包必须装到 /var/jb，否则装了等于没装
export THEOS_PACKAGE_SCHEME := rootless
# iOS 自带 dpkg 不认 lzma/xz，必须 gzip（CI 里还会用 dpkg-deb -Z gzip 强制重打一次）
export THEOS_PACKAGE_COMPRESSION := gzip

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YZZHook
YZZHook_FILES = YZZHook.xm
YZZHook_CFLAGS = -fobjc-arc -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Pinduoduo || true"
