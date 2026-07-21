# Coord Decrypt Static Library

从全模拟工程 `jni/jiemi` 单独抽出的坐标解密静态库，**不修改原工程源码**。

面向 Android NDK `arm64-v8a`，产出 `libcoord_decrypt.a`，由宿主实现 `CoordDriverBridge` 后链接对接。

## 目录

```
jni/
  Android.mk / Application.mk     # ndk-build 静态库
  include/                        # 对外头文件
    jiemi/coord_decrypt.h         # 解密 API
    jiemi/coord_driver_bridge.h   # 宿主必须实现的桥接接口
    disassembler.h
  src/jiemi/                      # 解密实现（原样拷贝）
  third_party/
    capstone/                     # AArch64 Capstone 源码
    unicorn/                      # Unicorn 头文件 + libunicorn.a
example/
  coord_driver_bridge_stub.cpp    # 桥接实现模板
  host_Android.mk.snippet         # 宿主对接示例
```

## 编译

需要已安装 Android NDK，并配置 `NDK_ROOT` / `ndk-build` 在 PATH 中。

```bash
ndk-build -C jni -j$(nproc)
```

产物：

- `obj/local/arm64-v8a/libcoord_decrypt.a`
- `obj/local/arm64-v8a/libcoord_capstone.a`
- 依赖预编译 `libunicorn.a`（随仓库提供）

## 对接

### 1. 头文件

```cpp
#include "jiemi/coord_decrypt.h"
#include "jiemi/coord_driver_bridge.h"
```

### 2. 实现桥接（宿主侧）

库本身**不包含**驱动/读内存实现。宿主必须提供：

```cpp
namespace CoordDriverBridge {
  bool Read(uint64_t address, void *buffer, size_t size);
  std::vector<std::pair<uintptr_t, uintptr_t>> GetScanRegions();
  bool GetGameThreadEnvironment(Environment &environment);
  bool GetFileDescriptorSize(int processId, uint64_t fileDescriptor, uint64_t &size);
}
```

参考 `example/coord_driver_bridge_stub.cpp`。

### 3. 调用 API

```cpp
CoordDecrypt::Tick(enabled, libUE4Base);
CoordDecrypt::Coordinate coord{};
if (CoordDecrypt::TryRead(sceneComponent, coord) ||
    CoordDecrypt::TryReadSmoothed(sceneComponent, coord)) {
  // use coord.x/y/z
}
CoordDecrypt::Shutdown();
```

### 4. 链接

在宿主 `Android.mk` 中：

```make
LOCAL_C_INCLUDES += $(COORD_DECRYPT_ROOT)/jni/include
LOCAL_STATIC_LIBRARIES += coord_decrypt
# 并编译你的 CoordDriverBridge 实现源文件
```

或先 `ndk-build` 本仓库，再以 `PREBUILT_STATIC_LIBRARY` 引入产物。详见 `example/host_Android.mk.snippet`。

## 依赖说明

| 组件 | 说明 |
|------|------|
| Capstone AArch64 | 源码编入 `libcoord_capstone.a` |
| Unicorn | 预编译 `libunicorn.a`，arm64-v8a |
| CoordDriverBridge | 宿主实现，不在本库内 |
| C++ STL | `c++_static`，C++20 |

## 许可

Capstone / Unicorn 遵循各自上游许可证（见 `third_party/` 内文件）。本仓库解密业务代码按原工程用途分发。
