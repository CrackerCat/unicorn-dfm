# unicorn-dfm

> **DFM 坐标解密静态库** · Unicorn + Capstone · Android NDK `arm64-v8a`

---

## 作者 / 开源群（请保留署名）

| | |
|---|---|
| **作者 Author** | **laolanya** |
| **开源群 Telegram** | **[@qihuaiCJ](https://t.me/qihuaiCJ)** |
| **仓库** | [github.com/laolanya123/unicorn-dfm](https://github.com/laolanya123/unicorn-dfm) |

```
╔══════════════════════════════════════════╗
║  Author : laolanya                       ║
║  TG     : @qihuaiCJ                      ║
║  Repo   : unicorn-dfm                    ║
╚══════════════════════════════════════════╝
```

二次分发、二次封装、对接进自有工程时，**请在文档与对外展示处保留上述署名**。

---

## 简介

`unicorn-dfm` 将 DFM 坐标解密（原 `jni/jiemi` CoordDecrypt）抽成可独立编译、可静态链接的 NDK 库：

- 产出 `libcoord_decrypt.a`（并链接 Capstone / Unicorn）
- 宿主只需实现 `CoordDriverBridge`（读内存 / 扫描区 / GameThread 环境）
- 不绑定具体驱动或 UI，方便对接任意宿主工程

原全模拟工程内的 `jni/jiemi` **无需也不应被本仓库修改**；本库为独立拷贝与封装。

---

## 功能一览

| 能力 | API / 说明 |
|------|------------|
| 每帧驱动 | `CoordDecrypt::Tick(enabled, libUE4Base)` |
| 读坐标 | `TryRead` / `TryReadSmoothed` |
| 重置 / 关闭 | `Reset` / `Shutdown` |
| Shellcode Dump | `DumpShellcode(libUE4Base)` |
| 环服务发现 | Capstone 反汇编分析 getter → ring layout |
| Unicorn 执行 | 模拟执行解密路径，产出明文坐标 |
| PAC / QARMA | 内置 `qarma_pac` 辅助 |
| 宿主桥接 | `CoordDriverBridge::{Read, GetScanRegions, GetGameThreadEnvironment, GetFileDescriptorSize}` |

---

## 目录结构

```
unicorn-dfm/
├── README.md                          # 本说明（含作者 / 开源群署名）
├── AUTHORS                            # 作者与开源群（醒目备案）
├── NOTICE                             # 分发须知
├── jni/
│   ├── Android.mk                     # 静态库构建
│   ├── Application.mk                 # arm64-v8a / c++_static
│   ├── include/                       # 【对外】头文件
│   │   ├── jiemi/coord_decrypt.h      # 解密 API
│   │   ├── jiemi/coord_driver_bridge.h
│   │   ├── coord_decrypt.h            # 扁平别名
│   │   ├── coord_driver_bridge.h
│   │   └── disassembler.h
│   ├── src/jiemi/                     # 解密实现
│   └── third_party/
│       ├── capstone/                  # AArch64 Capstone 源码
│       └── unicorn/                   # 头文件 + libunicorn.a
└── example/
    ├── coord_driver_bridge_stub.cpp   # 桥接实现模板
    └── host_Android.mk.snippet        # 宿主对接片段
```

---

## 快速开始

### 环境

- Android NDK（已验证 `r29`）
- 目标 ABI：`arm64-v8a`
- STL：`c++_static`，C++20

### 编译

在仓库根目录：

```bash
ndk-build -j8
```

Windows：

```bat
ndk-build.cmd -j8
```

产物：

| 文件 | 路径 |
|------|------|
| 主库 | `obj/local/arm64-v8a/libcoord_decrypt.a` |
| Capstone | `obj/local/arm64-v8a/libcoord_capstone.a` |
| Unicorn | 预编译随仓库：`jni/third_party/unicorn/lib/arm64-v8a/libunicorn.a` |

---

## 对接指南

### 1. 包含头文件

```cpp
#include "jiemi/coord_decrypt.h"
#include "jiemi/coord_driver_bridge.h"
```

将 `jni/include` 加入 `LOCAL_C_INCLUDES`。

### 2. 实现 CoordDriverBridge（宿主侧，必须）

本库**不内置**驱动读内存。宿主必须实现：

```cpp
namespace CoordDriverBridge {
  bool Read(uint64_t address, void *buffer, size_t size);
  std::vector<std::pair<uintptr_t, uintptr_t>> GetScanRegions();
  bool GetGameThreadEnvironment(Environment &environment);
  bool GetFileDescriptorSize(int processId, uint64_t fd, uint64_t &size);
}
```

`Environment` 字段：`processId` / `tls` / `pacgaLo` / `pacgaHi` / `tid`。

模板见 [`example/coord_driver_bridge_stub.cpp`](example/coord_driver_bridge_stub.cpp)。

### 3. 调用解密 API

```cpp
// 每帧
CoordDecrypt::Tick(/*enabled=*/true, libUE4Base);

CoordDecrypt::Coordinate coord{};
if (CoordDecrypt::TryReadSmoothed(sceneComponent, coord) ||
    CoordDecrypt::TryRead(sceneComponent, coord)) {
    // coord.x / coord.y / coord.z
}

// 退出时
CoordDecrypt::Shutdown();
```

### 4. 链接静态库

**方式 A：源码子工程**

```make
COORD_DECRYPT_ROOT := /path/to/unicorn-dfm
include $(COORD_DECRYPT_ROOT)/jni/Android.mk

# 你的可执行文件 / so
LOCAL_C_INCLUDES      += $(COORD_DECRYPT_ROOT)/jni/include
LOCAL_STATIC_LIBRARIES += coord_decrypt
LOCAL_SRC_FILES       += your_coord_driver_bridge.cpp
```

**方式 B：预编译 .a**

先对本仓库 `ndk-build`，再把 `libcoord_decrypt.a` / `libcoord_capstone.a` / `libunicorn.a` 以 `PREBUILT_STATIC_LIBRARY` 引入。片段见 [`example/host_Android.mk.snippet`](example/host_Android.mk.snippet)。

---

## 依赖

| 组件 | 来源 | 说明 |
|------|------|------|
| Capstone AArch64 | `third_party/capstone` | 编入 `libcoord_capstone.a` |
| Unicorn | `third_party/unicorn` | 预编译 `libunicorn.a`（arm64-v8a） |
| CoordDriverBridge | 宿主工程 | 读内存 / TLS / PAC 环境 |
| C++ STL | NDK `c++_static` | C++20 |

---

## 署名与分发

```
Author  : laolanya
TG Group: @qihuaiCJ   (https://t.me/qihuaiCJ)
Project : unicorn-dfm
```

- 详细备案见 [`AUTHORS`](AUTHORS)、[`NOTICE`](NOTICE)
- Capstone / Unicorn 遵循各自上游许可证（见 `third_party/`）
- 业务代码请保留作者与开源群标注

---

**laolanya** · 开源群 **[@qihuaiCJ](https://t.me/qihuaiCJ)** · **unicorn-dfm**
