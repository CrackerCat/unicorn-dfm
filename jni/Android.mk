# =============================================================================
# unicorn-dfm — DFM coordinate decrypt static library (NDK arm64-v8a)
#
#   Author  : laolanya
#   TG Group: @qihuaiCJ  (https://t.me/qihuaiCJ)
#   Repo    : https://github.com/laolanya123/unicorn-dfm
#
# Please keep this attribution when redistributing.
# =============================================================================

LOCAL_PATH := $(call my-dir)

# ---------------------------------------------------------------------------
# Prebuilt Unicorn (arm64-v8a)
# ---------------------------------------------------------------------------
include $(CLEAR_VARS)
LOCAL_MODULE := unicorn
LOCAL_SRC_FILES := third_party/unicorn/lib/$(TARGET_ARCH_ABI)/libunicorn.a
include $(PREBUILT_STATIC_LIBRARY)

# ---------------------------------------------------------------------------
# Capstone (AArch64 only) -> static library
# ---------------------------------------------------------------------------
include $(CLEAR_VARS)
LOCAL_MODULE := coord_capstone
LOCAL_CFLAGS := -O3 -Wall \
	-DCAPSTONE_HAS_ARM64 \
	-DCAPSTONE_USE_SYS_DYN_MEM \
	-DCAPSTONE_AARCH64_COMPAT_HEADER
LOCAL_C_INCLUDES := \
	$(LOCAL_PATH)/third_party/capstone \
	$(LOCAL_PATH)/third_party/capstone/include

CAPSTONE_SRC := \
	$(wildcard $(LOCAL_PATH)/third_party/capstone/*.c) \
	$(wildcard $(LOCAL_PATH)/third_party/capstone/arch/AArch64/*.c)
LOCAL_SRC_FILES := $(CAPSTONE_SRC:$(LOCAL_PATH)/%=%)
include $(BUILD_STATIC_LIBRARY)

# ---------------------------------------------------------------------------
# CoordDecrypt core -> static library (libcoord_decrypt.a)
# Host must provide CoordDriverBridge::* at link time.
# Author: laolanya | TG: @qihuaiCJ
# ---------------------------------------------------------------------------
include $(CLEAR_VARS)
LOCAL_MODULE := coord_decrypt
LOCAL_CPP_EXTENSION := .cpp
LOCAL_CFLAGS := -O3 -Wall -Wextra \
	-DJIEMI_WITH_UNICORN \
	-DCAPSTONE_HAS_ARM64 \
	-DCAPSTONE_USE_SYS_DYN_MEM \
	-DCAPSTONE_AARCH64_COMPAT_HEADER
LOCAL_CPPFLAGS := -O3 -Wall -Wextra -std=c++20 -fexceptions -frtti
LOCAL_C_INCLUDES := \
	$(LOCAL_PATH)/include \
	$(LOCAL_PATH)/src \
	$(LOCAL_PATH)/third_party/capstone \
	$(LOCAL_PATH)/third_party/capstone/include \
	$(LOCAL_PATH)/third_party/unicorn/include

LOCAL_SRC_FILES := \
	src/jiemi/coord_decrypt.cpp \
	src/jiemi/coord_decrypt_discovery.cpp \
	src/jiemi/coord_decrypt_execution.cpp \
	src/jiemi/coord_decrypt_dump.cpp \
	src/jiemi/qarma_pac.cpp

LOCAL_STATIC_LIBRARIES := coord_capstone unicorn
include $(BUILD_STATIC_LIBRARY)
