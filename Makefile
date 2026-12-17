export TARGET := iphone:clang:16.5:14.0
export ARCHS = arm64
export DEBUG = 0
export THEOS ?= $(HOME)/theos

INSTALL_TARGET_PROCESSES = Amazon

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AmazonCompat

AmazonCompat_FILES = Tweak.x
AmazonCompat_CFLAGS = -fobjc-arc
AmazonCompat_FRAMEWORKS = Foundation CoreFoundation UIKit

include $(THEOS_MAKE_PATH)/tweak.mk
