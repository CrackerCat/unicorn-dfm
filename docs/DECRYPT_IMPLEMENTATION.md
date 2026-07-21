# 解密详细实现

> **unicorn-dfm** · Author: **laolanya** · TG: **[@qihuaiCJ](https://t.me/qihuaiCJ)**

本文说明本库如何用 **Capstone 发现 + Unicorn 完整模拟** 解密 DFM SceneComponent 坐标。  
文中标注「每版重验」的数值会随游戏 / `libUE4.so` 更新变化，不得当永久常量。

---

## 1. 目标与边界

### 要解决什么

游戏对 `SceneComponent` 的世界坐标做了加密 / 间接化。直接读 `component+0x220`（Translation 明文槽）在加密 Actor 上不可用或不可信。真实路径会经过：

```text
公开 getter (libUE4)
  → trampoline / shellcode
  → 动态匿名区 entry
  → ring-service（按 component 计算私有 ring）
  → 写回 Transform
  → 回到 getter RET，X0 指向结果 Transform
```

本库在用户态用 Unicorn 重放这条路径，得到属于**当前 component** 的 XYZ。

### 本库不负责

| 项 | 说明 |
|----|------|
| 驱动读内存 | 由宿主实现 `CoordDriverBridge::Read` |
| 找 GameThread TLS / APGA / TID | 由 `GetGameThreadEnvironment` 提供 |
| UI / ESP / 自瞄 | 只提供 `TryRead` 坐标 |
| 改游戏内存 / Hook 真机指令 | 只读 + 本地模拟，不 patch 真机动态页 |

---

## 2. 模块划分

| 文件 | 职责 |
|------|------|
| `coord_decrypt.h` | 对外 API：`Tick` / `TryRead` / `Shutdown` 等 |
| `coord_driver_bridge.h` | 宿主必须实现的读内存 / 环境桥 |
| `coord_decrypt.cpp` | Session、6 worker 队列、坐标缓存、环境刷新 |
| `coord_decrypt_discovery.cpp` | 读动态区 + Capstone 发现 ring-service 布局 |
| `coord_decrypt_execution.cpp` | 页面快照、Unicorn `GetterExecution`、验收 |
| `coord_decrypt_dump.cpp` | 导出 getter 起始页（诊断） |
| `qarma_pac.cpp` | QARMA5 / PACGA（`key0=APGA_hi`, `key1=APGA_lo`） |
| `disassembler.h` | Capstone ARM64 封装与操作数解析 |

公共头**不暴露** Unicorn、SessionState、GetterExecution。

---

## 3. 总体数据流

```text
宿主每帧
  └─ CoordDecrypt::Tick(enabled, libUE4Base)
        ├─ 刷新 GameThread 环境（TLS / APGA / TID，约 5s）
        ├─ Capstone 发现 ring-service（首次或环境变化）
        └─ 为待解密 component 入队（同 component 同时仅一任务）

6 个 worker 并行
  └─ ExecuteDecryptTask(component)
        ├─ 冷路径：live Unicorn 跑 getter，收集访问页 → ComponentPagePlan
        ├─ 热路径：按 PagePlan 单遍抓不可变快照 → 固定快照重放
        ├─ SVC Hook：栈上匹配 component+0x210 → 注入 ringCalc 语义入口
        ├─ hashEnd 捕获 component ring
        └─ 验收：到 getter RET，X0 归属 ring，读 X0+0x10 的 XYZ

宿主绘制 / 自瞄
  └─ CoordDecrypt::TryRead / TryReadSmoothed(component, out)
        └─ 只返回已验收缓存；失败不回退读 +0x220
```

要点：

- **逐 Actor**：靠 `component+0x210` 进入隐藏 ring 计算，而不是共享全局结果槽。
- **固定快照重放**：验收只认快照重放结果，不缓存发现阶段或 RET 后的实时脏读。
- **用户态抓页串行**：全局 capture mutex，避免多 worker 交错打同一驱动通道。

---

## 4. 版本相关偏移（每版重验）

同一 `libUE4.so` Build ID 下通常固定；换包 / 换版本必须重验：

| 项 | 当前基线 | 含义 |
|----|----------|------|
| getter RVA | `0x0E738950` | 公开坐标 getter |
| getter 最终 RET | `getter+0x24` | `RET X30` |
| RootComponent | Actor `+0x180` | （宿主侧取 component） |
| ComponentToWorld | component `+0x210` | Transform 起点 / ring 入参 |
| Translation 原字段 | component `+0x220` | 仅对照诊断，非加密路径答案 |
| Transform 布局 | size `0x30` | Rot `+0x0`，XYZ `+0x10`，Scale `+0x1C` |
| shellcode 指针 | `*(getter+0xC)` | 每进程动态 |
| dynamic entry | `*(shellcode+0xA0)` | 每进程动态 |

**禁止写死进版本库的会话量**：PID、libUE4 基址、TLS、APGA、TID、fd、Actor/component 地址、ring/slot。

---

## 5. Capstone：ring-service 发现

入口：`DiscoverRingServiceLayout(getterAddress, layout, error)`。

### 5.1 动态区读取顺序

1. 读 `*(getter+0xC)` → shellcode  
2. 读 `*(shellcode+0xA0)` → entry  
3. 用 `GetScanRegions()` 定位 entry 所在匿名映射；否则从 entry 页向后读到不可读或安全上限（`0x400000`）  
4. 失败页填零，但 **entry 页必须可读**  
5. Capstone 从 **entry** 起反汇编，**禁止**从 regionBase 数据/零页线性扫

### 5.2 需要发现的布局（`RingServiceLayout`）

| 字段 | 语义 |
|------|------|
| `svc` | 动态区内唯一 SVC |
| `hashEnd` | hash 结束后写栈 / 产出 ring 的点 |
| `hashRegister` | hash 输出 GP 寄存器 |
| `ringCalc` | ring 计算服务入口 |
| `ringOffset` / `ringStride` | 同基本块 MADD/UMADDL 配对得到的偏移与步长 |
| `dispatcher` | 返回 dispatcher 的分支汇合 |
| `stateGuards` | 栈 offset → state selector |
| `legacyGuards` | 栈 offset → legacy fallthrough entry |

**禁止**写死单一 stack offset / selector / `B+4` 入口；必须按当前 dump 解析。

### 5.3 ring 归属公式

```text
finalX0 = ring + ringOffset + stride * slot
translation = *(finalX0 + 0x10)   // float x,y,z
```

注意：不要把 Translation 的 `+0x10` 再叠进归属公式；`finalX0` 已是 Transform 起点。

---

## 6. Unicorn：GetterExecution

### 6.1 模拟环境

- ARM64，最大 CPU model  
- `TPIDR_EL0` = GameThread TLS  
- `CNTFRQ_EL0` / `CNTVCT_EL0` / `CTR_EL0`：读**宿主真实寄存器**（不能用 Unicorn 默认值）  
- 地址规范化掩码：`0x00FFFFFFFFFFFFFF`  
- tagged 与 canonical 映射同一 host backing  
- PACGA：QARMA5，`key0=APGA_hi`，`key1=APGA_lo`，写回高 32 位  

### 6.2 控制流（完整 getter→RET）

```text
X0 = component
  ADD X0, #0x210
  trampoline → dynamic entry
  命中唯一 SVC（Code Hook，不改动态代码页、不 NOP）
      扫描 synthetic stack，找值 == component+0x210 的槽
      唯一命中 stateGuards 或 legacyGuards 之一
      设置 PC → ringCalc（或对应 legacy entry）
  hashEnd 捕获 ring
  guest 继续写 Transform
  回到公开 getter RET（LR == synthetic caller）
```

不变量：

- 第二次进入动态 SVC → 立即失败（state 未注入不能靠抬指令上限糊弄）  
- 未知 syscall **首次**即停，禁止 `-ENOSYS` 后空转  
- state/legacy：表内多重匹配或两表同时命中 → 失败；恰好一个才继续  

### 6.3 旧 syscall 合约（对照 / 兼容证明）

部分路径仍可能出现真机式三连（与 ring-service **互斥证明**）：

```text
gettid (178)  → 必须等于捕获环境的 GameThread TID
lseek  (62)   → 动态 fd，offset 0，whence 2；size 用 pidfd_getfd+fstat 现读
ioctl  (29)   → 同 fd，cmd 0xC030094C，栈缓冲 0x30；返回 -EINVAL(-22) 必须保留
```

把 ioctl 伪装成成功 `0` 会掉进零结果槽。fd 是进程局部资源，不跨执行缓存。

### 6.4 冷 / 热路径与 PagePlan

1. **冷路径**：live 跑 getter，记录访问页与最终 X0；双读确认后固化为不可变快照，发布 `ComponentPagePlan`  
2. **热路径**：按计划页单遍快捕；缺页最多补一次，再失败则废弃计划，等下一任务 relearn（不再前台追页多轮）  
3. 热重放优先精确 Code Hook（getter RET / ring SVC / hashEnd）+ 基本块计数；不兼容则回退完整 Hook，并记住该 component 需完整模式  

### 6.5 结果分类（验收）

| 模式 | 条件摘要 |
|------|----------|
| `passthrough` | `X0 == component+0x210`，PACGA=0，无 syscall，XYZ 合法（可与 +0x220 相同） |
| `decrypted_write` | 完整到 RET；ring-service：`PACGA≥1`、syscall=0、service/hashEnd 各 1、XYZ 12 字节写满、X0 归属 ring |
| `decrypted_reference` | 完整三 syscall 合约，最终 X0 离开 +0x210，引用已维护结果槽（`mask=0` 仍算已解密） |
| `rejected` | 未到 RET、LR 错、未知 syscall、协议错、短读、哨兵/全零 Transform、NaN、X0 非远程 Transform 等 |

拒绝哨兵包括：近单位零 Translation、零四元数、全零 Transform / Scale。

---

## 7. Session 与缓存策略

| 参数 | 值 | 含义 |
|------|----|------|
| worker 数 | 6 | 并行消费真人 component |
| 队列上限 | 512 | 过期任务丢弃（约 100ms） |
| 成功刷新 | 33ms | 默认申请刷新间隔 |
| 成功最大陈旧 | 250ms | 超期视为不可用 |
| 单点失败冷却 | 100ms | |
| 全局失败冷却 | 500ms | |
| 环境刷新 | 5s | TLS/APGA/TID |
| `TryReadSmoothed` | = `TryRead` | 兼容 API，无插值/外推 |

`pendingComponents` 保证同一 component 同时只有一个在途任务。缓存只保留最新可信坐标。

日志默认：`/sdcard/coord_decrypt.log`（可用宏改路径）。

---

## 8. 宿主对接契约

实现 `CoordDriverBridge`：

```cpp
bool Read(uint64_t address, void *buffer, size_t size);  // 必须满长度，短读即失败
std::vector<std::pair<uintptr_t, uintptr_t>> GetScanRegions();
bool GetGameThreadEnvironment(Environment &env);  // pid, tls, pacgaLo/Hi, tid
bool GetFileDescriptorSize(int pid, uint64_t fd, uint64_t &size);
```

推荐调用顺序：

```cpp
CoordDecrypt::Tick(true, libUE4Base);
CoordDecrypt::Coordinate c{};
if (CoordDecrypt::TryRead(sceneComponent, c)) {
  // 仅使用已验收坐标
}
CoordDecrypt::Shutdown();
```

解密开启时：**失败不要回退读 `component+0x220`**，避免把密文/脏数据当世界坐标。

---

## 9. 与旧「部分模拟」的区别

旧参考（如 unicornv87 一类）往往：

- 不跑到公开 getter RET  
- 直接 patch / NOP / 跳进 ringCalc  
- 只读一个动态 slot  

本库：

- **完整** `getter → RET`  
- **不修改**动态代码页  
- 用 SVC Code Hook 注入 ring 语义  
- 用 ring 归属 + XYZ 写掩码双重证明「算对且属于当前 component」  

---

## 10. 版本更新时建议流程

1. 校验 getter wrapper / 最终 RET  
2. 校验 `getter+0xC`、`shellcode+0xA0`  
3. Dump 当前 entry 动态区  
4. 同版本 Capstone 在电脑上复现发现点  
5. ≥2 个实时加密 component 验证：`decrypted_write`、ring/slot 不冲突、坐标不收敛  
6. 证据充分后再改 C++ 常量 / 发现逻辑  
7. 真机日志核对 `ring / slot / owned / hits / captures`

出现任一情况应阻塞发布：找不到唯一 SVC、无 hashEnd / stride 配对、service/hashEnd 命中次数≠1、最终 X0 不属于 ring、多 component 撞同一结果。

---

## 11. 署名

```text
Project : unicorn-dfm
Author  : laolanya
TG      : @qihuaiCJ  (https://t.me/qihuaiCJ)
```

二次分发请保留 README / AUTHORS / NOTICE 与头文件署名单行。
