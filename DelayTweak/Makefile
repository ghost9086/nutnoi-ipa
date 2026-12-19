THEOS_PACKAGE_SCHEME := roothide
TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := NutNoiDelay
NutNoiDelay_FILES := Tweak.m
NutNoiDelay_CFLAGS := -fobjc-arc
NutNoiDelay_LDFLAGS := -lsubstrate
NutNoiDelay_FRAMEWORKS := UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
