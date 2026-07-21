# unicorn-dfm

> **DFM 坐标解密静态库** · Unicorn + Capstone · Android NDK `arm64-v8a`

[![Author](https://img.shields.io/badge/Author-laolanya-blue)](https://github.com/laolanya123)
[![TG](https://img.shields.io/badge/TG-%40qihuaiCJ-26A5E4)](https://t.me/qihuaiCJ)
[![Repo](https://img.shields.io/badge/Repo-unicorn--dfm-success)](https://github.com/laolanya123/unicorn-dfm)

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

`unicorn-dfm` 把 DFM（三角洲行动）SceneComponent 世界坐标解密抽成可独立编译的 NDK **静态库**：

- 用 **Capstone** 从当前进程动态区发现 ring-service 布局  
- 用 **Unicorn** 从公开 getter **完整模拟到 RET**，按 component 算出私有 ring 并读出 XYZ  
- 宿主只实现 `CoordDriverBridge`（读内存 / 扫描区 / GameThread TLS·APGA·TID）  
- 不绑定具体驱动或 UI，方便接到任意工程  

**详细原理与实现**（必读）：[`docs/DECRYPT_IMPLEMENTATION.md`](docs/DECRYPT_IMPLEMENTATION.md)

---

## 解密在做什么（一句话）

加密 Actor 不能信 `component+0x220`。本库模拟真实 getter：经 shellcode / 动态 entry / **ring-service**，在 Unicorn 里跑到 getter `RET`，用

```text
finalX0 = ring + ringOffset + stride * slot
XYZ     = *(finalX0 + 0x10)
```

拿到**属于当前 component** 的明文坐标。

```text
Tick(libUE4)
   │
   ▼
发现 ring-service (Capstone)     6× worker 队列
   │                                    │
   └──────────► Unicorn 跑 getter ──────┤
                  SVC Hook → ringCalc   │
                  hashEnd → ring        │
                  RET → 验收 XYZ        │
                                        ▼
                                 TryRead(component) → x,y,z
```

---

## 功能一览

| 能力 | API / 说明 |
|------|------------|
| 每帧驱动 | `CoordDecrypt::Tick(enabled, libUE4Base)` |
| 读坐标 | `TryRead` / `TryReadSmoothed`（当前行为相同，无插值） |
| 重置 / 关闭 | `Reset` / `Shutdown` |
| Shellcode Dump | `DumpShellcode(libUE4Base)`（getter 起始页，诊断用） |
| 环服务发现 | Capstone：SVC / hashEnd / ringCalc / offset / stride / guards |
| Unicorn 执行 | 完整 getter→RET；PACGA + 可选 syscall 合约 + ring 归属证明 |
| QARMA5 PAC | `qarma_pac`（APGA hi/lo） |
| 宿主桥接 | `Read` / `GetScanRegions` / `GetGameThreadEnvironment` / `GetFileDescriptorSize` |

---

## 目录结构

```
unicorn-dfm/
├── README.md
├── AUTHORS / NOTICE
├── docs/
│   └── DECRYPT_IMPLEMENTATION.md   # 解密详细实现（架构 / 发现 / 模拟 / 验收）
├── jni/
│   ├── Android.mk / Application.mk
│   ├── include/                    # 对外头文件
│   │   └── jiemi/coord_decrypt.h
│   │   └── jiemi/coord_driver_bridge.h
│   ├── src/jiemi/                  # 解密实现
│   └── third_party/
│       ├── capstone/
│       └── unicorn/                # 头文件 + libunicorn.a (arm64-v8a)
└── example/
    ├── coord_driver_bridge_stub.cpp
    └── host_Android.mk.snippet
```

---

## 快速开始

### 环境

- Android NDK（已用 `r29` 验证）
- ABI：`arm64-v8a` · STL：`c++_static` · C++20

### 编译

```bash
ndk-build -j8
```

| 产物 | 路径 |
|------|------|
| 主库 | `obj/local/arm64-v8a/libcoord_decrypt.a` |
| Capstone | `obj/local/arm64-v8a/libcoord_capstone.a` |
| Unicorn | `jni/third_party/unicorn/lib/arm64-v8a/libunicorn.a` |

---

## 对接（最短路径）

```cpp
#include "jiemi/coord_decrypt.h"
#include "jiemi/coord_driver_bridge.h"

// 1) 实现 CoordDriverBridge::*（见 example/coord_driver_bridge_stub.cpp）
// 2) 链接 libcoord_decrypt.a（会拉上 capstone + unicorn）

CoordDecrypt::Tick(true, libUE4Base);
CoordDecrypt::Coordinate c{};
if (CoordDecrypt::TryRead(sceneComponent, c)) {
    // c.x, c.y, c.z  —— 仅使用已验收结果；失败勿回退读 +0x220
}
CoordDecrypt::Shutdown();
```

```make
UNICORN_DFM_ROOT := /path/to/unicorn-dfm
include $(UNICORN_DFM_ROOT)/jni/Android.mk
LOCAL_C_INCLUDES      += $(UNICORN_DFM_ROOT)/jni/include
LOCAL_STATIC_LIBRARIES += coord_decrypt
LOCAL_SRC_FILES       += your_coord_driver_bridge.cpp
```

更多链接方式见 [`example/host_Android.mk.snippet`](example/host_Android.mk.snippet)。

### 宿主必须提供的环境

| 字段 | 用途 |
|------|------|
| `tls` (`TPIDR_EL0`) | 模拟线程局部 |
| `pacgaLo` / `pacgaHi` | QARMA5 / PACGA |
| `tid` | `gettid` 必须匹配 GameThread |
| 扫描区 | 定位动态 entry 匿名映射 |
| fd size | `lseek` 合约用 `pidfd_getfd + fstat` 现读 |

---

## 实现摘要（详情见 docs）

1. **发现**：`getter+0xC` → shellcode，`shellcode+0xA0` → entry；Capstone 从 entry 解析唯一 SVC、hashEnd、ringCalc、stride。  
2. **执行**：Unicorn 设 TLS/计数器/PAC；SVC Hook 在栈上匹配 `component+0x210`，注入 ringCalc，**不改**动态代码页。  
3. **验收**：到达 getter `RET` 且 LR 正确；`PACGA≥1`；ring-service 命中各 1 次；`finalX0` 归属当前 ring；XYZ 12 字节完整且非哨兵。  
4. **调度**：最多 6 worker；同 component 单飞；热路径用 `ComponentPagePlan` 固定快照重放。  

当前 getter RVA 基线：`0x0E738950`（**每版重验**）。完整契约、结果分类、与旧部分模拟差异见：

→ [`docs/DECRYPT_IMPLEMENTATION.md`](docs/DECRYPT_IMPLEMENTATION.md)

---

## 依赖

| 组件 | 说明 |
|------|------|
| Capstone AArch64 | 源码编入 `libcoord_capstone.a` |
| Unicorn | 预编译 `libunicorn.a` |
| CoordDriverBridge | 宿主实现 |
| NDK `c++_static` | C++20 |

---

## 署名与分发

```
Author  : laolanya
TG Group: @qihuaiCJ   (https://t.me/qihuaiCJ)
Project : unicorn-dfm
```

- [`AUTHORS`](AUTHORS) · [`NOTICE`](NOTICE)  
- Capstone / Unicorn 遵循各自上游许可证（`third_party/`）  
- 业务代码请保留作者与开源群标注  

---

**laolanya** · 开源群 **[@qihuaiCJ](https://t.me/qihuaiCJ)** · **unicorn-dfm**
