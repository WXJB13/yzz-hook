export TARGET := iphone:clang:latest:15.0
export ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YZZHook
YZZHook_FILES = YZZHook.xm
YZZHook_CFLAGS = -fobjc-arc -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Pinduoduo || true"
