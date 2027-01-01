TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = Tapper
Tapper_FILES = Tapper.m
Tapper_CFLAGS = -fobjc-arc
Tapper_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/library.mk
