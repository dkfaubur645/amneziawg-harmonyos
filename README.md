# AmneziaWG for HarmonyOS

[AmneziaWG Android](https://github.com/amnezia-vpn/amneziawg-android) 的 HarmonyOS 移植版。

**纯用户态实现（免 root）**：隧道由 **libwg-go** 在独立的 `VpnExtensionAbility` 进程
（`org.amnezia.awg:vpn`）中建立，主进程负责编排——UI、配置解析、端点解析、
CommonEvent 状态机与统计展示。

- **包名**：`org.amnezia.awg`　**版本**：3.1.20260814（versionCode 12）
- **设备**：phone / tablet　**兼容**：SDK 5.0.0(12) → 6.1.1(24)
- **权限**：`GET_NETWORK_INFO`（网络监听）、`INTERNET`（端点 DNS 解析）
- **语言**：base / en_US / zh_CN　**主题**：亮色 / 暗色（`dark/` 色值限定符）
- **ABI**：`arm64-v8a`、`x86_64`

## 目录结构

```
amneziawg-harmonyos/
├── AppScope/
│   └── app.json5                    # 应用级配置（包名、版本、图标）
├── entry/
│   ├── libs/
│   │   ├── arm64-v8a/libwg-go.so    # Go 用户态后端（预编译产物）
│   │   └── x86_64/libwg-go.so
│   ├── src/main/
│   │   ├── cpp/
│   │   │   ├── CMakeLists.txt       # 原生构建（libentry.so）
│   │   │   ├── init.cpp             # NAPI 模块注册
│   │   │   ├── napi_init.cpp        # wgGo 命名空间绑定
│   │   │   └── wg_go.cpp/.h         # libwg-go 符号桥接
│   │   ├── ets/
│   │   │   ├── AmneziaApp.ets       # 应用单例（backend + manager + context）
│   │   │   ├── backend/
│   │   │   │   ├── Backend.ets      # Backend 接口、Tunnel、Statistics、异常
│   │   │   │   ├── GoBackend.ets    # Go 后端（主进程编排器）
│   │   │   │   └── VpnExtensionBridge.ets  # 跨进程协议 + 配置存储 + TunnelHandoff
│   │   │   ├── components/
│   │   │   │   └── ThemeChrome.ets  # 共享 UI 组件（PageHeader、卡片、按钮）
│   │   │   ├── config/
│   │   │   │   ├── Attribute.ets    # Key=value 属性解析器
│   │   │   │   ├── Config.ets       # AWG 配置解析/序列化
│   │   │   │   ├── InetAddresses.ets # IP 地址解析（InetAddr/ParseException）
│   │   │   │   ├── InetEndpoint.ets # 端点 host:port
│   │   │   │   ├── InetNetwork.ets  # 地址/掩码网络
│   │   │   │   ├── Interface.ets    # [Interface] 段
│   │   │   │   └── Peer.ets         # [Peer] 段
│   │   │   ├── configstore/
│   │   │   │   ├── ConfigStore.ets  # 存储接口
│   │   │   │   └── FileConfigStore.ets # 文件配置存储（filesDir/tunnels/*.conf）
│   │   │   ├── crypto/
│   │   │   │   ├── Curve25519.ets   # Curve25519 ECDH
│   │   │   │   ├── Key.ets          # 密钥编解码（base64/hex）
│   │   │   │   └── KeyPair.ets      # 密钥对
│   │   │   ├── entryability/
│   │   │   │   ├── EntryAbility.ets # 主 Ability（UI 进程）
│   │   │   │   └── VpnExtensionAbility.ets # VPN 扩展（:vpn 进程）
│   │   │   ├── entrybackupability/
│   │   │   │   └── EntryBackupAbility.ets # 备份扩展
│   │   │   ├── model/
│   │   │   │   ├── ObservableTunnel.ets # 可观察隧道包装（@Observed）
│   │   │   │   └── TunnelManager.ets    # 隧道管理器
│   │   │   ├── native/
│   │   │   │   ├── NativeModule.ets     # NAPI 模块类型声明
│   │   │   │   └── vpnExtensionExt.d.ts # 影子声明（updateVpnAuthorizedState）
│   │   │   ├── pages/
│   │   │   │   ├── Index.ets          # 主页隧道列表（卡片 + 启动按钮）
│   │   │   │   ├── TunnelDetail.ets   # 隧道详情（统计、连接）
│   │   │   │   ├── TunnelEditor.ets   # 配置编辑器
│   │   │   │   ├── AddTunnels.ets     # 导入/创建
│   │   │   │   ├── Settings.ets       # 设置
│   │   │   │   └── LogViewer.ets      # 日志查看器
│   │   │   ├── util/
│   │   │   │   ├── AppLog.ets         # 内存日志环形缓冲
│   │   │   │   ├── ErrorMessages.ets  # 错误消息本地化
│   │   │   │   ├── LanguageManager.ets
│   │   │   │   ├── NetworkState.ets
│   │   │   │   ├── QuantityFormatter.ets
│   │   │   │   ├── ThemeManager.ets
│   │   │   │   └── UserKnobs.ets      # 偏好设置
│   │   │   └── viewmodel/
│   │   │       ├── ConfigProxy.ets      # 配置表单绑定代理
│   │   │       ├── InterfaceProxy.ets   # Interface 表单绑定代理
│   │   │       └── PeerProxy.ets        # Peer 表单绑定代理
│   │   ├── module.json5              # 模块配置（权限、Ability、扩展）
│   │   └── resources/
│   │       ├── base/element/         # 默认字符串、颜色
│   │       ├── base/profile/         # 页面路由、备份配置
│   │       ├── base/media/           # 图标（亮色）
│   │       ├── dark/element/         # 暗色主题颜色
│   │       ├── dark/media/           # 图标（暗色）
│   │       ├── en_US/element/        # 英文
│   │       └── zh_CN/element/        # 中文
│   ├── src/ohosTest/                 # 单元测试（hypium）
│   ├── build-profile.json5           # 构建配置（externalNativeOptions）
│   ├── hvigorfile.ts
│   └── oh-package.json5
├── hvigor/
│   └── hvigor-config.json5           # hvigor 配置（modelVersion 6.0.0）
├── tools/
│   └── awg-ohos-build/               # libwg-go.so 构建源与脚本（见 libwg-go 编译章节）
│       ├── build_wggo_ohos.sh        # aarch64 构建（主脚本）
│       ├── build_wggo_x86_ohos.sh    # x86_64 构建（GOOS=openharmony）
│       ├── build_wggo_ohos_x86.sh    # x86_64 旧变体（已过时，留档）
│       ├── udp_probe.c               # UDP egress 探针（诊断工具）
│       ├── libwg-go/                 # 构建源（api-ohos.go + go.mod + vendor-src）
│       └── out/                      # 构建产物（aarch64/x86_64 libwg-go.so）
├── build-profile.json5               # 产品/签名配置
├── hvigorfile.ts
└── oh-package.json5
```

## 架构

### 进程拆分

`VpnConnection.create()` 返回的 tun fd 只在扩展进程内有效，所以隧道的整个
建立过程都住在扩展进程里：

- **主进程**（`EntryAbility` + `GoBackend`）：UI、配置解析、端点 DNS 解析、
  CommonEvent 编排、统计展示、liveness/内存 watchdog。
- **`:vpn` 扩展进程**（`VpnExtensionAbility`）：持有 `VpnConnection` 与
  libwg-go 会话（`create` → `protect` → `awgTurnOn`），并用 `awgGetConfig()`
  转储应答统计拉取。

### CommonEvent 协议

| 事件 | 方向 | 载荷 |
|---|---|---|
| `org.amnezia.awg.VPN_STATE` | 扩展 → 主进程 | `VpnStateEvent` JSON（code、detail、connectId、tunnelName、handle、tunFd） |
| `org.amnezia.awg.VPN_STATS_QUERY` | 主进程 → 扩展 | — |
| `org.amnezia.awg.VPN_STATS_REPLY` | 扩展 → 主进程 | `awgGetConfig()` 转储 |

状态码：`CODE_TUNNEL_CREATING` / `CODE_TUNNEL_CREATED` / `CODE_GO_TURNING_ON` /
`CODE_CONNECTED` / `CODE_DISCONNECTED` / `CODE_ERROR`。

**connectId 会话纪元**：每次 bring-up 递增并随 want 传入，扩展在每个状态事件里
回显；`handleStateEvent()` 顶部过滤陈旧事件（旧纪元的事件来自被回收的扩展进程，
不能清空新会话的簿记）。`-1` 是扩展 onDestroy 的显式哨兵，放行。

### 配置流

1. `setState(UP)` 解析端点主机名（见下），构建 `VpnConfig` JSON 与 libwg-go
   settings 字符串，**先**持久化到偏好存储（`awg_vpn_store`）**再**启动扩展。
2. `startVpnExtensionAbility(want)` 通过 `want.parameters` 携带 JSON；系统 VPN
   授权对话框后扩展可能被无参 want 重启，此时从存储恢复配置。
3. 扩展创建隧道、保护 Go socket、执行 `awgTurnOn()`，上报
   `CODE_TUNNEL_CREATED` / `CODE_CONNECTED`。
4. 统计按需拉取：主进程发布 `VPN_STATS_QUERY` 并解析 `VPN_STATS_REPLY`
   （握手任务 + 连接期间 3 s 后台刷新）。
5. **liveness/内存 watchdog**（15 s 节拍）在 `/proc` 中监视 `:vpn` 进程：
   进程消失（连续 `WATCHDOG_FAILURE_THRESHOLD = 3` 次）或 RSS 越过
   `EXT_MEMORY_LIMIT_KIB`（3.5 GB）即把隧道标记 DOWN。**无自动重连**，重连为
   手动操作。comm 匹配接受 TASK_COMM_LEN 截断后的进程名形态（`org.amnezia`
   前缀或 `:vpn` 后缀）——严格全名匹配从未命中，曾造成误判 DOWN；DOWN 判定后
   若扩展仍能找到，下一次 bring-up 会重新武装 watchdog（误判自愈，上限 3 次）。

### 端点解析

libwg-go settings 串的端点解析是 `netip.ParseAddrPort`（纯数字、无 DNS），所以
主机名端点必须在 ArkTS 侧先解析：

- `GoBackend.resolveEndpoints()` 遍历各 peer 端点，非数字的走
  `resolveEndpoint()`：`connection.getAddressesByName(host)`（INTERNET 权限；
  注意 SDK 中是 `getAddressesByName` 而非 `getAllAddressesByName`，返回扁平
  `NetAddress { address, family?, port? }`）。
- IPv4 优先（`family === 1`，沿用 Android 的 DNS64/IPv6-NAT 规避策略）。
- 最多 `DNS_RESOLUTION_RETRIES = 10` 次、每次间隔 `DNS_RESOLUTION_RETRY_DELAY_MS`
  1 s；失败抛 `BackendException(DNS_RESOLUTION_FAILURE)`。
- 结果 `ep.setResolved(...)` 缓存到端点对象；数字端点在 `InetEndpoint.parse`
  时即标记 resolved。

### 2203002 重试上限

扩展报 2203002（"VPN exist already"）时，`establishVpnTunnel()` 先
`stopVpnExtension()` 再递归重试，`ESTABLISH_RETRY_MAX = 1` 封顶——第二次
2203002 说明 stop 未生效，抛 `TUN_CREATION_ERROR`（防无限递归）。

### 持久化

| 存储 | 位置 | 内容 |
|---|---|---|
| 隧道配置 | `filesDir/tunnels/*.conf` | 每条隧道一个 conf 文件（`FileConfigStore`） |
| 偏好 | `settings`（UserKnobs） | 暗色主题、语言、开发者模式、最近隧道等 |
| VPN 启动参数 | `awg_vpn_store`（VpnConfigStore） | VpnConfig JSON + settings 串（扩展恢复用） |
| 备份 | `backup_config.json` | include `files/tunnels`、`files/preferences` |

## 构建

### 环境

- DevEco Studio（含 hvigor 与 OpenHarmony SDK）
- `DEVECO_SDK_HOME` 指向 SDK 根目录；`NODE_HOME` 指向 hvigor 自带 Node
- Go 工具链（仅重建 `libwg-go.so` 时需要；`entry/libs/<abi>/` 下已带预编译产物）

### 命令行构建 HAP

```powershell
$env:DEVECO_SDK_HOME = "D:\softs\DevEco Studio\sdk"
$env:NODE_HOME = "D:\softs\DevEco Studio\tools\node"
$env:PATH = "$env:NODE_HOME;$env:PATH"

& "D:\softs\DevEco Studio\tools\hvigor\bin\hvigorw.bat" `
  --mode module -p module=entry@default -p product=default `
  -p buildMode=debug assembleHap --no-daemon
```

产物：`entry/build/default/outputs/default/entry-default-signed.hap`。
构建约 10–20 s；`exit code 1` 是 PowerShell 把 hvigor 的 stderr 警告记成
NativeCommandError 的假象，以 `BUILD SUCCESSFUL` 为准。

已知构建警告（3 条，均为既有项）：`resolveDone!` 确定性赋值、
`libentry.so` napi 校验提示、`settings.setValue` 的 MANAGE_SETTINGS 权限提示
（4 参形式写自身 bundle 条目免权限，MANAGE_SETTINGS 仅 6 参 domain 形式需要）。

### 原生库

C/C++ 原生模块由 hvigor 的 CMake 集成构建（`entry/src/main/cpp`，
`entry/build-profile.json5` 的 `externalNativeOptions`）：

- **`libentry.so`** — NAPI 模块，暴露 `wgGo` 命名空间（`init.cpp`、
  `napi_init.cpp`、`wg_go.cpp`）。构建 `arm64-v8a` 与 `x86_64`。
- **`libwg-go.so`** — Go 用户态实现，用 OHOS 工具链编译后随
  `entry/libs/<abi>/` 分发。它作为 **DT_NEEDED** 依赖链接进 `libentry.so`
  （而非 dlopen）：Go 运行时使用 initial-exec TLS，musl 加载器在 dlopen 路径
  下拒绝（"initial-exec TLS resolves to dynamic definition"）。链接后加载器在
  进程启动时带起它，桥接层用 `dlsym(RTLD_DEFAULT, ...)` 解析 `awg*` 符号；
  `wg_go.cpp` 保留 dlopen 候选路径作为依赖未预加载进程的兜底。
  完整编译流程见下方 [libwg-go 编译](#libwg-go-编译harmonyos--ohos) 章节。
- `awg` / `awg-quick` CLI 工具——用户态构建不需要。

## libwg-go 编译（HarmonyOS / OHOS）

> Go 数据面的编译流程：amneziawg-go（WireGuard-Go 的 Amnezia 分支）+ OHOS
> 适配层（`api-ohos.go`）编译为 `libwg-go.so`，由 C++ bridge（`libentry.so`
> 的 `wg_go.cpp`）加载，在 VpnExtensionAbility 进程内跑隧道。
> 构建源与脚本位于 **`tools/awg-ohos-build/`**（构建在 WSL 内执行，脚本通过
> `/mnt/d/...` 直接读写 Windows 侧）。

### 总体结构

```
amneziawg-go/v3 v3.1.20260814 (amnezia-vpn/amneziawg-go)
        │  vendor 化 + 3 处 OHOS 补丁（见"vendor 补丁"）
        ▼
tools/awg-ohos-build/libwg-go/          ← 构建源（WSL 侧 staging 到 $HOME/awgbuild/libwg-go）
   api-ohos.go                          ← OHOS 变体（api-android.go 改写）
   go.mod / go.sum                      ← replace 指向 vendor-src
   vendor-src/amneziawg-go/             ← vendored amneziawg-go（带补丁）
   Makefile                             ← 上游 Android 构建参考（未被 OHOS 脚本使用）
        │  GOOS=openharmony + OHOS NDK clang-15 交叉编译
        ▼
tools/awg-ohos-build/out/{aarch64,x86_64}/libwg-go.so   ← 构建产物
        │  cp（sha256 双向校验）
        ▼
entry/libs/{arm64-v8a,x86_64}/libwg-go.so               ← App 打包位置
        │  hvigorw assembleHap（DoNativeStrip 剥离符号，补丁保留）
        ▼
entry-default-signed.hap → 安装到设备
        │  运行时：libentry.so (wg_go.cpp) dlopen → dlsym 6 个 awg* 符号
        ▼
VpnExtensionAbility 进程：tun fd (SCM_RIGHTS) → awgTurnOn → 隧道
```

**导出符号**（C++ 侧 wg_go.cpp dlsym 的 6 个核心 + 2 个调优钩子）：

| 符号 | 签名 | 用途 |
|---|---|---|
| `awgTurnOn` | `(char* ifName, int tunFd, char* settings) -> int` | 启动隧道，返回 handle 或 -1 |
| `awgTurnOff` | `(int handle)` | 停止隧道（关 monitor + UAPI + device） |
| `awgGetConfig` | `(int handle) -> char*` | IpcGet 实时快照（rx/tx 统计来源） |
| `awgGetSocketV4` | `(int handle) -> int` | 绑定 socket fd（protectSocket 用） |
| `awgGetSocketV6` | `(int handle) -> int` | 同上 v6 |
| `awgVersion` | `() -> char*` | 版本字符串 |
| `awgSetPoolMax` | `(int n)` | 池上限调优（编译期默认 4096） |
| `awgSetMemLimit` | `(int mib)` | Go 堆软预算调优（默认 512 MiB） |
| `awgTriggerStackDump` | `() -> int` | 诊断：SIGUSR2 等价物（dlsym 自调） |

### 编译环境（WSL）

- **宿主机**：Windows + WSL Ubuntu；脚本用 `/mnt/d/...` 路径直接读写 Windows 侧。
- **Go 工具链**：OpenHarmony SIG 的 Go fork（普通 Go 不行，需原生 `GOOS=openharmony`）：
  - 下载 `go1.26.7.ohosv1r1.linux-amd64.tar.gz`（gitcode.com/openharmony-sig/ohos_golang_go/releases）
  - sha256 `72018074c0d706aa5082f699b7071f3ff99f12ec6d4f3b0ba29bbf50e63121c2`
  - 解压到 `$HOME/sdk/go1.26.7-ohos`（脚本约定 `GOROOT`）
  - 注意别下错包：`go1.24.5.ohosv1r1` 仅源码；`HiShell` 版是终端 Go 非交叉编译器
  - 关键能力：`GOOS=openharmony` 目标、net 栈 OHOS 适配（getifaddrs 读 MAC +
    NDK 回退）、**GD TLS 模型**（arm64 c-shared 自动 `-ftls-model=global-dynamic`，
    库的 TLS 引用变成 `R_AARCH64_TLSDESC` 重定位，musl ≥ 1.2.4 可解析）、
    runtime 修正（environ 全局符号、Fallocate stub）
- **Linux OHOS NDK**（clang-15 + musl sysroot）：
  - huaweicloud 镜像 `ohos-sdk 6.1.1-LTS` → `native-linux-x64-6.1.0.47-Release.zip`
  - 解压到 `$HOME/ohos-native-linux/native`（脚本约定 `NDK`）
  - 两个坑：`llvm/bin/clang` 是断链 stub → `ln -sf clang-15 .../clang`；
    `llvm/lib/libxml2.so.16` 是 17 字节链接 → 重建指向 `libxml2.so.2.14.0`
- **GOPROXY**：阿里云镜像 + goproxy.cn 回退（本 WSL 到 proxy.golang.org 超时）
- **WSL 注意**：空闲后 `/dev/null`、`/tmp` 可能消失 → `wsl --shutdown` 重启即恢复

### 构建脚本

| 脚本 | 目标 | 说明 |
|---|---|---|
| `build_wggo_ohos.sh` | **aarch64**（真机） | GOOS=openharmony GOARCH=arm64，GD TLS 自动。**主脚本** |
| `build_wggo_x86_ohos.sh` | **x86_64**（模拟器） | GOOS=openharmony GOARCH=amd64，**无 -tags netgo**（见坑 6） |
| `build_wggo_ohos_x86.sh` | x86_64 旧变体 | GOOS=linux + `-tags netgo`，**已过时**（产生 STATIC_TLS 库），留档 |

脚本统一约定：

```bash
GOROOT=$HOME/sdk/go1.26.7-ohos
NDK=$HOME/ohos-native-linux/native
SRC=$HOME/awgbuild/libwg-go          # WSL 侧 staging 目录
OUT=/mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/out/<arch>

# ① 环境变量
export PATH=$GOROOT/bin:$PATH
export GOTOOLCHAIN=local             # go.mod 写 toolchain go1.26.7
export GOFLAGS=-mod=mod
export GOPROXY="https://mirrors.aliyun.com/goproxy/,https://goproxy.cn,direct"
export CC=$NDK/llvm/bin/clang
export CGO_ENABLED=1
export GOOS=openharmony              # aarch64 与 x86_64 相同
export GOARCH=<arm64|amd64>
# ② cgo 交叉编译参数（triple 随架构：aarch64-linux-ohos / x86_64-linux-ohos）
export CGO_CFLAGS="--target=<TRIPLE> --sysroot=$NDK/sysroot -D__MUSL__ -ftls-model=global-dynamic"
export CGO_LDFLAGS="--target=<TRIPLE> --sysroot=$NDK/sysroot -Wl,-soname=libwg-go.so -Wl,--build-id=none -lhilog_ndk.z -lm"
# ③ UAPI socket 目录（Android Makefile 的 -X 等价物）
export GO_LDFLAGS="-X github.com/amnezia-vpn/amneziawg-go/v3/ipc.socketDirectory=/data/storage/el2/base/cache/amneziawg"
```

- `-ftls-model=global-dynamic`：**GD TLS**（aarch64 是 fork 自动加，x86_64 脚本
  显式加）——从源头消灭 "initial-exec TLS resolves to dynamic definition" 失败。
- `-Wl,-soname=libwg-go.so`：SONAME（libentry.so 以 DT_NEEDED 引用，必须一致）。
- `-lhilog_ndk.z -lm`：hilog 日志库 + 数学库。
- **`-X ipc.socketDirectory` 为什么必须**：UAPI unix socket 默认在
  `/var/run/amneziawg`，app 沙箱不可写（mkdir EACCES）→ 改为 el2 cache 目录
  （扩展进程共享 app 沙箱）。路径必须 < ~100 字符（UDS bind 限制 107）。
- **staging 步骤**（脚本 [2/3]）：`rm -rf $SRC` 后从
  `tools/awg-ohos-build/libwg-go/` 拷 `api-ohos.go`、`go.mod`、`go.sum`、
  `vendor-src/`（WSL 侧无 D: 挂载时回退 `$HOME/awgbuild/libwg-go/vendor-src`，
  两份需保持同步）。**vendor 必须 stage**：go.mod 的 replace 指向
  `./vendor-src/amneziawg-go`，补丁全在里面。

### 构建命令

```bash
# 真机（aarch64）
bash /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/build_wggo_ohos.sh aarch64

# 模拟器（x86_64）
bash /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/build_wggo_x86_ohos.sh
```

核心构建命令：

```bash
go build -buildmode=c-shared -ldflags="$GO_LDFLAGS" -o "$OUT/libwg-go.so" . 2>&1 \
  | grep -vE 'DBG movTLSReg|DBG doelf' | tail -40
```

- `-buildmode=c-shared`：产出 C 共享库（+ 头文件 libwg-go.h，仅校验用）。
- `tail -40` 而非 `head -40`：`head` 的 SIGPIPE 在 `set -e` 下会让 x86_64 构建
  **静默丢产物**（已修）。

### 源码结构

**api-ohos.go（OHOS 适配层）**——`api-android.go` 的 OHOS 变体：

- **hilog 日志**：`OH_LOG_PrintMsg(0, level, 0x0001, tag, msg)`（无 liblog）；
  日志 tag：`AmneziaWG/<ifName>`、`AmneziaWG/Mem`（内存监控）、
  `AmneziaWG/Stacktrace`（栈 dump）。
- **导出签名**：`//export` 函数收 `*C.char`/`C.int` 而非 Go `string`——与
  `cpp/wg_go.cpp` 的 dlsym 类型转换一致。
- **awgTurnOn 流程**：`tun.SetIfaceName("vpn-tun")`（补丁核心）→
  `CreateUnmonitoredTUNFromFD(tunFd)`（fd 来自 VpnConnection.create 的
  SCM_RIGHTS 交接）→ `conn.NewStdNetBind()` → `device.NewDevice` →
  `IpcSet(settings)` → `DisableSomeRoamingForBrokenMobileSemantics()` →
  UAPI listener → `device.Up()` → handle 注册 → `startMemMonitor(handle)`。
- **内存补丁**（2026-12-16 泄漏调查产物）：`poolMaxBuffersDefault = 4096`、
  `memLimitDefault = 512 MiB`；`awgSetPoolMax/awgSetMemLimit` 导出覆盖
  （0 = 保留包默认）；`startMemMonitor` goroutine 每 15 s hilog 一行，
  HeapInuse > 1400 MiB → SetGCPercent(10) + 一次性 stack dump + heap profile。
- **tun fd 说明**：fd 是 netsysnative 服务经 SCM_RIGHTS 交接的 read/write
  引用，但 OHOS 内核按 caller credentials 门控 tun ioctl → TUNGETIFF 对 app
  进程 EACCES → 接口名恒为 `vpn-tun`（netmanager 约定），所以先 seed 名字。

**vendor 补丁清单（3 处，全部可审计）**：

| # | 文件 | 补丁 | 目的 |
|---|---|---|---|
| 1 | `vendor-src/amneziawg-go/tun/tun_linux.go` | `SetIfaceName(name)` + `ifaceNameSeed`；`nameSlow()` 在 TUNGETIFF errno≠0 且 seed 非空时返回 seed；`initFromFlags()` EACCES 时 `err=nil; batchSize=1` | **真机 awgTurnOn=-1 根因**：SCM_RIGHTS fd 的 TUNGETIFF 被 HarmonyOS 内核按 caller credentials 门控（EACCES），seed 名字跳过 ioctl |
| 2 | `vendor-src/amneziawg-go/device/pools.go` | `var PoolMaxBuffers uint32` 包级旋钮 + 5 个 `*Live` atomic.Int64 池活计数 | 内存泄漏调查：区分 Go 堆保留 vs cgo/musl 侧增长；池上限运行时可调 |
| 3 | `vendor-src/amneziawg-go/device/queueconstants_{default,windows,android}.go` | `PreallocatedBuffersPerPool` const→var + 默认 **4096**（对齐 Android 档；ios 档本来就 var=1024 不动） | 上游 wireguard-go PR #69（`Allow buffer memory growth to be limited at run time`）；OHOS 命中 default 档 |

> 交互注意：`NewWaitPool` 的回退条件是 `max == 0 → PoolMaxBuffers`。只改
> default 档为 4096 而 awgTurnOn 仍无条件 `PoolMaxBuffers = 4096`，
> PoolMaxBuffers 永不生效。现状：包默认 4096 兜底，`awgSetPoolMax(n)`（n≠0）
> 同时改两个旋钮。当前 C++ bridge 未绑定 awgSetPoolMax/awgSetMemLimit →
> 实际生效值 = 编译期默认 4096。

go.mod 的 replace：

```go
// OHOS: vendored amneziawg-go with the tun/TUNGETIFF EACCES fix ...
replace github.com/amnezia-vpn/amneziawg-go/v3 => ./vendor-src/amneziawg-go
```

### 产物与校验

| 目录 | 大小 | 说明 |
|---|---|---|
| `out/aarch64/libwg-go.so` | 5,329,480 B | 真机（entry/libs/arm64-v8a） |
| `out/x86_64/libwg-go.so` | 5,512,488 B | 模拟器（entry/libs/x86_64） |
| `out/{aarch64,x86_64}/libwg-go.h` | 2,724 B | c-shared 附带头文件（仅校验用） |

部署：`entry/libs/{arm64-v8a,x86_64}/libwg-go.so`（与 out/ **字节一致**，
sha256 双向校验；部署是 plain cp，无 strip——strip 由 hvigor DoNativeStrip
在打包时做，补丁存活：从 HAP 提取后仍带 vpn-tun 字面量）。

**必须通过的校验清单**：

```bash
# 1. 文件类型 + SONAME + NEEDED（应只有 libhilog_ndk.z.so + libc.so）
readelf -d libwg-go.so | grep -E 'SONAME|NEEDED'

# 2. 导出符号（6 个核心 awg* + 2 调优钩子 + _cgoexp_ stub）
llvm-nm -D libwg-go.so | grep awg

# 3. TLS 重定位（GD 模型）：每个库恰好 1 个
#   aarch64: R_AARCH64_TLSDESC；x86_64: R_X86_64_GLOB_DAT __tls_get_addr
readelf -r libwg-go.so | grep -i tls

# 4. PT_TLS Filesz=0（binary-sign-tool 变通）+ FLAGS_1 NOW|NODELETE
readelf -l libwg-go.so | grep -A1 PT_TLS
readelf -d libwg-go.so | grep FLAGS_1

# 5. PR #69 值校验：.noptrdata 内 4 字节 = 0x00001000 (4096 LE)
llvm-nm libwg-go.so | grep PreallocatedBuffersPerPool   # → d（noptrdata）

# 6. TUNGETIFF 补丁编译进来了：tun.ifaceNameSeed 符号 + "vpn-tun" 字面量
strings libwg-go.so | grep -c 'vpn-tun'
```

**x86_64 的 TLS 坑（为什么必须 GOOS=openharmony）**：

- fork 的平台矩阵只注册 `openharmony/arm64` 的 c-shared/pie；运行时入口只有
  `rt0_openharmony_arm64.s` → openharmony/amd64 理论上不存在。实测
  `build_wggo_x86_ohos.sh`（GOOS=openharmony GOARCH=amd64，**不加** netgo）
  能构建且产出 GD 重定位（go/build 的 openharmony↔linux 文件等价映射）。
- **旧变体 `build_wggo_ohos_x86.sh`（GOOS=linux + -tags netgo）的失败模式**：
  netgo 同时丢掉 fork 的 OHOS ifaddrs glue（在 `cgo && !netgo` 文件里）并产生
  STATIC_TLS/initial-exec 库 → 模拟器 musl loader 报
  `Error relocating libwg-go.so: setuid: initial-exec TLS resolves to dynamic
  definition` → libentry.so 加载失败 → 整个 NAPI 模块不可用 →
  GoBackend.bringUp() 抛 UNABLE_TO_START_VPN。
- 早期 aarch64 上 `-tags netgo` 还会导致 `undefined: _C_struct_ifaddrs` 编译
  错误——**两个架构都不要加 -tags netgo**。

### 部署 + 重编 HAP

```bash
# 部署（sha256 双向校验）
cp out/aarch64/libwg-go.so /mnt/d/AI/awg/amneziawg-harmonyos/entry/libs/arm64-v8a/libwg-go.so
cp out/x86_64/libwg-go.so  /mnt/d/AI/awg/amneziawg-harmonyos/entry/libs/x86_64/libwg-go.so
sha256sum out/aarch64/libwg-go.so entry/libs/arm64-v8a/libwg-go.so   # 两端一致
```

```powershell
# 重编 HAP（Windows 侧，见上文"构建"章节的完整命令）
cd D:\AI\awg\amneziawg-harmonyos
& "D:\softs\DevEco Studio\tools\hvigor\bin\hvigorw.bat" --mode module -p module=entry@default -p product=default -p buildMode=debug assembleHap --no-daemon
```

### 运行时加载（App 侧）

- **加载路径**：`NativeModule.ets` 的 `wgGoSandboxPath(context)` =
  `<bundleCodeDir>/libs/<abi>/libwg-go.so`（按 deviceInfo.abiList 逐个尝试）。
  MUSL linker 按 namespace 隔离 dlopen：app 进程只能加载自己 bundle 目录 +
  system-open 库，白名单外报 `check ns accessible failed`。
- **C++ bridge**：`cpp/wg_go.cpp` dlopen（沙箱路径 hint 优先，失败回退
  soname / RTLD_DEFAULT 预加载 / /proc/self/maps 发现）→ dlsym 6 个 awg* 符号。
  libentry.so 以 DT_NEEDED 链接 libwg-go.so，WG0 预加载路径
  （resolveSymbols(RTLD_DEFAULT)）依然适用。
- **hilog 标签**：`AmneziaWG/<ifName>`（隧道日志）、`AmneziaWG/Mem`（内存监控，
  15 s 一行）、`AmneziaWG/Stacktrace`（SIGUSR2 / awgTriggerStackDump）。

### 内存补丁背景

2026-12-16 真机调查：扩展进程 ~20 MB/s RssAnon 泄漏，~5-6 min 被 LowMemoryKill。

- **根因**：`device/queueconstants_default.go` 的 `PreallocatedBuffersPerPool = 0`
  （OHOS 非 android 平台命中 default 档）→ WaitPool 无背压，4 KiB/包无上限增长。
- **上游同模式**：wireguard-go PR #69 / amneziawg-go PR #152。
- **修复**：default 档 0→4096（PR #69 const→var）+ pools.go 旋钮/活计数 +
  api-ohos.go 启动时应用 + mem monitor。每池封顶 4096，messageBuffers
  4096×64 KiB ≈ 256 MiB，池合计最坏 ~1.3 GB；池到顶后接收侧 Get() 阻塞 →
  内核丢 UDP。GOMEMLIMIT 512 MiB 软预算仍生效。
- **设备验证**：连隧道跑压测 → `hdc shell hilog | grep 'AmneziaWG/Mem'`：
  `msg=` 池 live 持续增 → 封顶 4096 实锤；pools 全平但 RssAnon 仍涨 →
  堆外（musl/cgo）→ 转 gdb/hipro。

### 常见坑汇总

| # | 坑 | 现象 | 解法 |
|---|---|---|---|
| 1 | DevEco Windows NDK 只有 .exe clang | WSL 构建无 CC | 用 Linux OHOS NDK（`~/ohos-native-linux/native`） |
| 2 | NDK `llvm/bin/clang` 是断链 stub | clang 不存在 | `ln -sf clang-15 .../llvm/bin/clang` |
| 3 | NDK `libxml2.so.16` 17 字节链接解成普通文件 | clang 启动报 libxml2 错 | 重建符号链接 → libxml2.so.2.14.0 |
| 4 | go.mod `toolchain go1.26.7` + GOTOOLCHAIN=local | go 拒绝构建 | 用 go1.26.7.ohosv1r1（满足 1.26.7） |
| 5 | proxy.golang.org 超时 | go mod download 挂 | GOPROXY 阿里云 + goproxy.cn |
| 6 | x86_64 加 `-tags netgo` | `undefined: _C_struct_ifaddrs` / initial-exec TLS 重定位失败（musl loader 报 setuid 错，libentry 加载失败） | **不加 netgo**，GOOS=openharmony（GD TLS） |
| 7 | 构建输出 `head -40` | SIGPIPE + set -e → x86_64 静默丢产物 | `tail -40` |
| 8 | UAPI socket 目录 `/var/run/amneziawg` | 沙箱 mkdir EACCES | `-X ipc.socketDirectory=/data/storage/el2/base/cache/amneziawg`（<100 字符） |
| 9 | TUNGETIFF EACCES（真机 awgTurnOn=-1） | `CreateUnmonitoredTUNFromFD: failed to get name of TUN device` | vendor tun_linux.go 补丁 + `SetIfaceName("vpn-tun")` |
| 10 | PT_TLS Filesz≠0 | binary-sign-tool 签名报错 | fork 已修（openharmony 目标 PT_TLS off） |
| 11 | dlopen 报 `check ns accessible failed` | MUSL namespace 白名单 | 传沙箱路径 hint（wgGoSandboxPath），别用绝对路径 |
| 12 | 下错 Go 包 | go1.24.5.ohosv1r1 仅源码 / HiShell 版非交叉编译器 | 用 `go1.26.7.ohosv1r1.linux-amd64.tar.gz` |
| 13 | WSL 空闲后 /dev/null、/tmp 消失 | 脚本莫名失败 | `wsl --shutdown` 重启 |
| 14 | vendor-src 两份不同步 | WSL 无 D: 挂载时 stage 旧 vendor | 保持 tools/awg-ohos-build 与 WSL 侧 vendor-src 同步 |

### 诊断工具

- **udp_probe**（`tools/awg-ohos-build/udp_probe.c`，非 libwg-go 流程）：UDP
  egress 探针，OHOS NDK clang 单独编译，验证设备/模拟器 UDP 出网。
- **SIGUSR2 诊断**：`kill -USR2 <ext-pid>`（或 `awgTriggerStackDump` 经 dlsym
  自调）→ 全 goroutine 栈 dump 到 hilog + live-object heap profile 写
  `/data/storage/el2/base/cache/amneziawg/heap-N.dump`。

## 单元测试

`entry/src/ohosTest/`（hypium）：

- `Config.test.ets` — 配置 parse/serialize 往返、代理表单往返、RFC 7748
  已知答案（Curve25519 DH 两条向量 + basepoint）、KeyFormats 坏输入分支
  （KeyFormatException 前缀契约）。
- `List.test.ets` — 测试套件注册。

## Android → HarmonyOS 映射

| Android | HarmonyOS |
|---------|-----------|
| `Application.kt` | `AmneziaApp.ets`（单例） |
| `MainActivity.kt` | `EntryAbility.ets` + `Index.ets` |
| `TunnelListFragment.kt` | `Index.ets` |
| `TunnelDetailFragment.kt` | `TunnelDetail.ets` |
| `TunnelEditorFragment.kt` | `TunnelEditor.ets` |
| `SettingsActivity.kt` | `Settings.ets` |
| `AddTunnelsSheet.kt` | `AddTunnels.ets` |
| `LogViewerActivity.kt` | `LogViewer.ets` + `util/AppLog.ets` |
| `Config.java` | `Config.ets` |
| `Interface.java` | `Interface.ets` |
| `Peer.java` | `Peer.ets` |
| `InetEndpoint.java` | `InetEndpoint.ets` |
| `InetNetwork.java` | `InetNetwork.ets` |
| `InetAddresses.java` | `InetAddresses.ets` |
| `Attribute.java` | `Attribute.ets` |
| `Key.java` | `Key.ets` |
| `KeyPair.java` | `KeyPair.ets` |
| `Curve25519.java` | `Curve25519.ets` |
| `Backend.java` | `Backend.ets`（接口） |
| `GoBackend.java` | `GoBackend.ets` |
| `Tunnel.java` | `Backend.ets`（Tunnel 接口） |
| `Statistics.java` | `Backend.ets`（Statistics 类） |
| `BackendException.java` | `Backend.ets`（BackendException） |
| `StatusCallback.java` | `Backend.ets`（StatusCallback） |
| `TunnelManager.kt` | `TunnelManager.ets` |
| `ObservableTunnel.kt` | `ObservableTunnel.ets` |
| `ConfigStore.kt` | `ConfigStore.ets` |
| `FileConfigStore.kt` | `FileConfigStore.ets` |
| `UserKnobs.kt` | `UserKnobs.ets` |
| `QuantityFormatter.kt` | `QuantityFormatter.ets` |
| `ErrorMessages.kt` | `ErrorMessages.ets` |
| `NetworkState.kt` | `NetworkState.ets` |
| `TunnelImporter.kt` | `AddTunnels.ets`（文件选择器一半） |
| `ConfigProxy.kt` | `viewmodel/ConfigProxy.ets` |
| `InterfaceProxy.kt` | `viewmodel/InterfaceProxy.ets` |
| `PeerProxy.kt` | `viewmodel/PeerProxy.ets` |
| `GoBackend.java`（natives） | `native/NativeModule.ets` + `cpp/wg_go.cpp` |
| `GoBackend.VpnService` | `VpnExtensionAbility.ets` + `VpnExtensionBridge.ets` |
| `DataStore<Preferences>` | `@kit.ArkData preferences` |
| `BroadcastReceiver` | Common Event（TODO：boot receiver） |
| `QuickTileService` | Form / Widget（TODO） |
| `logcat` | `AppLog` 环形缓冲 + hilog |

### 后端实现

只有一个后端：**GoBackend** —— 通过 `libentry.so` 的 `wgGo` NAPI 命名空间触达
amneziawg-go 用户态库，隧道由 `VpnExtensionAbility` 进程建立（见架构）。
内核模块（`amneziawg.ko` + `awg-quick`）root 后端随用户态转型一并移除，
其 `RootShell`/`ToolsInstaller`/`AwgQuickBackend` 层已删除。

## 功能现状

- [x] NAPI/C++ 原生模块（`libentry.so`：libwg-go 桥接）
- [x] 配置导入文件选择器（`picker.DocumentViewPicker`）
- [x] 密钥生成 UI（TunnelEditor 生成按钮）
- [x] Peer 编辑器表单字段（ConfigProxy/InterfaceProxy/PeerProxy）
- [x] 隧道详情统计定时器 + QuantityFormatter
- [x] 多选删除（Index 选择模式）
- [x] 日志查看器（AppLog 环形缓冲）
- [x] ohosTest 接线（`Config.test.ets` + `List.test.ets`）
- [x] `Curve25519.ets` `pack()` 逐字节位对齐修复（RFC 7748 向量）
- [x] VpnExtensionAbility 隧道建立（双进程 bring-up）
- [x] `libwg-go.so` 随 `entry/libs/<abi>/` 分发（DT_NEEDED 链接）
- [x] 暗色主题（ThemeManager + `dark/` 颜色限定符）
- [x] 应用图标 / 媒体资源（真实 PNG，base + dark）
- [x] 中英文本地化（base/en_US/zh_CN 资源）
- [x] 端点主机名解析（`connection.getAddressesByName`，IPv4 优先，10 次重试；
      libwg-go settings 串是 `netip.ParseAddrPort`-only，主机名必须在 ArkTS
      侧先解析）
- [x] 主页列表卡片 + 每卡片启动/停止按钮（一键连接，不进详情页）
- [ ] 二维码扫描（`@kit.ScanKit`）
- [ ] Zip 包导入（TunnelImporter .zip 一半）
- [ ] Boot completed receiver（CommonEvent）
- [ ] 快捷设置磁贴（Form/Widget）
- [ ] `Key.ets` 私钥生成走 CSPRNG（`cryptoFramework.createRandom`）

## 相关文档

- **`AUDIT.md`** — 2026-12-17 复审报告：30+ 条发现与修复执行记录
  （connectId 纪元过滤、2203002 重试上限、端点解析、死代码清理、RFC 7748
  测试、watchdog 误判修复、peer 增删移除、主页 UI 优化等）。
- **`tools/awg-ohos-build/`** — libwg-go.so 构建源与脚本（编译流程见上文
  "libwg-go 编译"章节；构建脚本内的路径已随目录迁移更新）。
