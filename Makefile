TARGET := iphone:clang:latest:12.0
ARCHS = arm64

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DynamicPeninsula
DynamicPeninsula_FILES = Tweak.x DIIsland.m
DynamicPeninsula_CFLAGS = -fobjc-arc
DynamicPeninsula_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore CallKit AudioToolbox AVFoundation
DynamicPeninsula_LDFLAGS = -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk

APPLICATION_NAME = DynamicPeninsulaPrefs
DynamicPeninsulaPrefs_FILES = PrefsApp/main.m
DynamicPeninsulaPrefs_CFLAGS = -fobjc-arc
DynamicPeninsulaPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore
DynamicPeninsulaPrefs_INSTALL_PATH = /Applications
DynamicPeninsulaPrefs_RESOURCE_DIRS = PrefsApp/Resources

include $(THEOS_MAKE_PATH)/application.mk
