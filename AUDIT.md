# amneziawg-harmonyos 复审报告（2026-12-17）

范围：`entry/src/main`（ets + cpp）、`entry/src/ohosTest`、module/app/build 配置、README。
方法：全量重读（GoBackend / VpnExtensionAbility / VpnExtensionBridge / TunnelManager /
ObservableTunnel / config 层 7 文件 / crypto 3 文件 / viewmodel 3 文件 / 6 个页面 /
components / util 8 文件 / cpp 3 文件），逐项 grep 验证"是否还有调用方"。
上一轮清理（诊断日志、probe 设施、死代码、README 重写）确认全部在位，HAP 构建通过。

> **修复执行状态（同日）：按第六节动手顺序执行完毕——#1–#4、#5–#19、
> #20–#32 全部处理，HAP 构建通过（BUILD SUCCESSFUL，仅 3 条既有警告：
> resolveDone! 确定性赋值、libentry.so napi 校验、MANAGE_SETTINGS 权限提示）。
> 未处理项：仅 #24（低价值，可留作后续）。**

### 33. 🎨 主页列表优化 + 每卡片启动按钮（2026-12-17 用户指令）

- 主页（Index.ets）视觉与交互优化：
  - 卡片加 `shadow`（radius 12 / offsetY 2，新 `shadow` 颜色资源：
    base `#14000000`、dark `#40000000`），左右 padding 14→16；
  - 左侧状态圆点改为纯 10px 状态点（去掉 36px 大底圆），右侧 `›` 箭头
    换成 44px 圆形**启动/停止按钮**：UP = 实心 primary 圆 + 白色 ■（点击
    停止），DOWN = 描边圆 + 绿色 ▶（点击启动），切换中显示 LoadingProgress；
  - 新 `start` 字符串 key（base/en_US "Start"、zh_CN "启动"）备用。
- 启动逻辑：Index.toggleTunnel() 走 `manager.setTunnelState(tunnel, UP)`
  （与 TunnelDetail.toggleTunnel 同一入口；setTunnelState 内部 getConfigAsync
  自动拉 config）；`startingTunnels: Set<string>` @State 防双击 + 在飞时
  显示 spinner；完成后靠 manager.notifyChanged + TunnelState 变化重渲染。
  注意 Stack 无 justifyContent（ArkUI 限制），外层包 Column 居中。
- 长按进入多选、单击进详情、删除流程均不变。

### 33b. 🎨 已连接胶囊与标题分列（2026-12-17 用户追加）

- **Index 列表项**：名称 + StatPill 原共用一列（Column 上下堆叠）→ StatPill
  移出为独立列，行布局变为 [状态点] [名称] [已连接胶囊] [启动按钮]；
  StatPill 补传 `revision`（胶囊内部隐藏消费者，保证状态变化即时重渲染）。
- **TunnelDetail hero 卡**：大标题 "Connected" + 名称列 + 右侧 StatPill 三连
  （状态显示三处）→ 大标题改为**隧道名称**（20px Bold，与 PageHeader 标题
  一致），胶囊独立成列且离线文案统一为 `disconnected`（原 `offline`，与
  标题/表头一致）。

### 33c. ✂️ 已连接胶囊整体删除（2026-12-17 用户追加）

- 33b 的分列仍显多余 → 胶囊从**主页**与**详情页** hero 全部删除，
  连接状态只由颜色表达：主页左侧 10px 状态点（绿/黄/灰）、详情页 hero
  64px 圆点 + 表头 subtitle。
- Index.ets：删 StatPill 列 + 导入；TunnelDetail.ets：删 hero 右侧
  StatPill + 导入。
- `StatPill` 组件（ThemeChrome）保留——已零调用方，属共享组件库，
  可留可删（倾向保留，后续页面可能复用）。

### 32. 🔧 watchdog 存活检测误判（实机发现，2026-12-17）

- 现象：VPN 连接成功后过一段时间（3 tick × 15 s ≈ 45 s），界面显示已断开，
  实际隧道仍在运行。
- 根因：`findVpnExtensionPid()` 用 `/proc/<pid>/comm` 精确匹配
  `amnezia.awg:vpn`，但 comm 受 TASK_COMM_LEN 限制**截断到 15 字符**：
  `org.amnezia.awg:vpn`（19 字符）→ `org.amnezia`（与主进程同名、不含
  `:vpn` 后缀）→ 永远匹配不上 → 每 tick 判 "process missing" →
  3 tick 后把**活着的**隧道标记 DOWN。#31 删自动重连前该误判被自动重连
  掩盖（断开→自动重连→再断开循环），删除后暴露为"显示已断开"。
  佐证：`isVpnExtensionAlive()` 同样永远返回 false → 注释里记录的
  "bringUp 预清理防 2203002" 实际从未生效过。
- 修法（三层）：
  1. **comm 匹配放宽**：`isVpnProcessComm()` 接受 `endsWith(':vpn')` 或
     `startsWith('org.amnezia')`（截断后主进程 comm 也命中——安全，
     判定只在隧道被认 UP 时才有意义，内存阈值检查同理不受影响）；
  2. **误判自愈**：`WATCHDOG_SPURIOUS_RESET_MAX = 3`——误判 DOWN 后用户
     重连时 `bringUp()` 探测到 :vpn 仍存活 → 重新武装 watchdog 并让
     UP 转换正常完成（原先会 "Tunnel already up" 拒绝重连，只能手动
     断开再重连）；
  3. 计数器在 `startLivenessPolling()` 复位，防重连风暴。
- 行为：真实死亡检测保留（进程消失 3 tick → DOWN，无重连）；内存阈值
  路径不变；误判自愈最多 3 次。

## 复审结论

本轮清理没有引入回归；`toAwgQuickString`（FileConfigStore 落盘用）、
`isTunnelNameInvalid`、`Statistics.isStale()`、`getRunningTunnelNames`、
dnsListeners/peerListListeners（PeerProxy 排除私网 IP 用）、`InetAddr.equals`、
`InetEndpoint.equals` 均确认存活。剩余问题按优先级如下。

## 一、高优先级 —— 正确性（建议先修）

### 1. ✅ connectId 会话纪元从未被校验（陈旧事件可清空新会话簿记）

- 协议侧已就绪：扩展端 `publishState()` 把 connectId 放进事件 JSON
  （VpnExtensionAbility.ets:415-430），主进程 `parseStateEvent()` 也解析了它
  （VpnExtensionBridge.ets:80-89），注释明确承诺"stale sessions are filtered by
  comparing it against the current epoch"（VpnExtensionBridge.ets:59-62）。
- 但 `handleStateEvent()`（GoBackend.ets:1087）从头到尾没有比较
  `event.connectId` 与 `this.connectId`。CODE_ERROR / CODE_DISCONNECTED 的
  簿记清理（:1105-1130、:1137-1161）无条件执行。
- 触发链：watchdog 误判 :vpn 消失 → `onExtensionDead()` 清簿记 + 重连
  （:516-555）→ 旧扩展进程被 AMS 延迟回收，其 onDestroy 发布
  `DISCONNECT`（:137，connectId=-1 或旧纪元）→ 若新 bring-up 已完成，
  这条迟到 DISCONNECT 把**新会话**的 currentTunnel/handle/cachedConfig 全部
  清空并 notifyTunnelsChanged —— 隧道实际在跑，UI 显示离线。
  反向竞态同样成立（新 CONNECTED 落在旧 DISCONNECT 之后时无影响，但顺序
  反过来就中招）。
- 修法：`handleStateEvent()` 顶部加一行纪元过滤（`-1` 是扩展端 onDestroy
  的显式哨兵，放行）：
  ```ts
  if (event.connectId >= 0 && event.connectId !== this.connectId) {
    hilog.warn(...); return;
  }
  ```

### 2. ✅ 域名端点解析死路（`setResolved()` 永远没人调）

- `resolveEndpoints()`（GoBackend.ets:1201-1219）循环 10 次、每秒检查
  `ep.getResolved() === null`；但全工程 grep 确认 **`setResolved()` 只有
  定义**（InetEndpoint.ets:74），没有任何调用方。
- 连锁后果：`Peer.toAwgUserspaceString()`（Peer.ets:77-82）只在 resolved
  非空时输出 `endpoint=` → 域名端点的 tunnel 即使不抛
  DNS_RESOLUTION_FAILURE，settings 串里也没有 endpoint。目前表现：
  域名端点 100% 失败（带域名端点的 conf 一连接就报 DNS_RESOLUTION_FAILURE）。
- 修法（二选一）：
   - 完整实现：`resolveEndpoints` 里对每个非数字 host 用
     `connection.getDefaultNet()` + 系统 DNS 查询（或先 `@ohos.net.dns` 的
     `dns.getMachingAddresses`/`connection.getNetCapabilities` 路线）解析出
     IPv4/IPv6 后 `ep.setResolved(InetEndpoint.parse(ip + ':' + port))`；
   - 临时降级：`toAwgUserspaceString` 在 `getResolved() === null` 且
     `resolvedFlag === false` 时直接输出 `endpoint=` + 原 host（libwg-go 的
     Go 侧自带解析，可能本来就支持域名），并删掉 resolveEndpoints 的 10 秒
     等待。先实机验证 libwg-go 是否接受域名，再决定删哪边。

   **✅ 已按"完整实现"处理**（实测 libwg-go 的 ParseEndpoint 是
   `netip.ParseAddrPort`，纯数字、无 DNS——域名必死，降级方案不成立）。
   `resolveEndpoint()` 逐 peer 调用 `connection.getAddressesByName(host)`
   （INTERNET 权限，已声明；**注意 SDK 里是 getAddressesByName 不是
   getAllAddressesByName**，且返回扁平 `NetAddress { address, family?, port? }`
   而非 `{ address: { address, family } }`），IPv4 优先（family===1），
   10 次重试 ×1 s，失败抛 DNS_RESOLUTION_FAILURE。#19 随之落定：
   resolvedFlag/resolved/setResolved/getResolved 保留（被解析链使用），
   `toString` bracket 判断加 `InetAddr.parseIPv6(host) !== null` 双保险。

### 3. ✅ 2203002 重试无上限

- GoBackend.ets:811-815：`establishVpnTunnel` 收到 2203002（"VPN exist
  already"）后 `stopVpnExtension()` + 无参递归 `return this.establishVpnTunnel(...)`。
  每次递归 `connectId++`、重新 30s 超时、重新写 store。若 stop 之后扩展进程
  仍存活（AMS 回收慢），第二次 create 又报 2203002 → 无限递归 + 每轮
  connectId 增长。
- 修法：加一个重试计数（模块级或实例级），上限 1 次；超限抛
  TUN_CREATION_ERROR。

  **✅ 已实现**：`establishVpnTunnel(tunnel, config, retry = 0)` +
  `ESTABLISH_RETRY_MAX = 1`；2203002 分支 retry<1 时 stop+重试，超限抛
  TUN_CREATION_ERROR。

### 4. ✅ `setStateInternal` 的 actionInFlight 静默丢弃

- GoBackend.ets:590-595：并发第二个 bring-up 时 `warn` + `return`，调用方
  无法区分"已生效"和"被丢弃"。实际入口：`TunnelManager.setTunnelState`
  连点（UI 有 isToggling 防护，但 watchdog 自动重连 :546 与手动切换可并发）
  以及 `setState` 的恢复路径（:574-581 先 down 再 up，两次都走
  setStateInternal——第一次正常、第二次若第一次还没结束就被丢）。
- 修法：actionInFlight 期间改为等待/排队（简单做法：把在飞 promise 存下来
  await 它），或至少让 `setStateInternal` 返回 boolean 并在被丢弃时抛
  BackendException，让调用方能看到。

  **✅ 已实现**：`actionPromise` 字段记录在飞动作；`setStateInternal` 等待
  后按目标状态重查（UP && currentTunnel===tunnel → 已生效返回；DOWN &&
  tunnel!==currentTunnel → 已生效返回），动作体拆出 `runStateAction()`。

## 二、中优先级 —— 死代码（安全删除）

> **处理状态（2026-12-17）：#5–#18 已全部删除并通过 hvigor 构建验证
> （BUILD SUCCESSFUL，仅 3 条既有警告）。#19（InetEndpoint resolved 链）
> 按要求暂缓，与高优先级 #2 端点解析联动处理。**

| # | 位置 | 现状 | 说明 |
|---|------|------|------|
| 5 ✅ | GoBackend.ets:269-288 `getLastHandshake()` + Backend.ets:108 接口成员 + GoBackend.ets:22 注释 | 零调用方（TunnelDetail 用的是自己的私有同名方法，从 Statistics 读取） | 删接口成员 + 实现 + 注释一行 |
| 6 ✅ | GoBackend.ets:165 `bringUpConnected`（:696 写、:1174 写，零读） | 只被删掉的 race 日志读过 | 删字段 + 两处写 |
| 7 ✅ | GoBackend.ets:156 `lastExtRssKib`（:450 写，零读） | 注释自称 diagnostics 但没人消费 | 删字段 + 赋值行 |
| 8 ✅ | ThemeManager.ets:32 `isDark`（:53 写，零读） | 注释说"exposed so pages can pick fallback values"，无页面使用 | 删字段 + 赋值行 + 文档注释 |
| 9 ✅ | TunnelManager.ets:23 `haveLoaded`（:162 写，零读） | 移植残留 | 删字段 + 赋值 |
| 10 ✅ | UserKnobs.ets:122-128 `getAllowRemoteControlIntents`/`setAllowRemoteControlIntents` | 零调用方（Android 的 intent 控制移植残留） | 删两个方法 |
| 11 ✅ | LanguageManager.ets:29 `resolvedTag`（:111 写，零读） | 同上 | 删字段 + 赋值行 |
| 12 ✅ | TunnelManager.ets:138-163 trace 日志 4 条（'onCreate: enumerating/enumerated/done'、'onTunnelsLoaded: added/notifying'） | 上一轮诊断日志清理的同类残留（当时只扫了 GoBackend/VpnExt/TunnelDetail/FileConfigStore） | 删 4 行 hilog.info（保留 error 分支的） |
| 13 ✅ | Key.ets:200-208 `hashCode()` | 零调用方（ArkTS 无 Map<Key> 用法；Java 移植残留） | 删方法 |
| 14 ✅ | InetEndpoint.ets:88-94 `hashCode()`、`lastResolution` 字段（:16、:23、:76） | 零调用方 / lastResolution 只写不读 | 各删 |
| 15 ✅ | InetAddresses.ets:106-112 `hashCode()`、InetNetwork.ets:63-65 `hashCode()` | 零调用方（InetNetwork.hashCode 调 InetAddr.hashCode，整链死） | 各删 |
| 16 ✅ | InetAddresses.ets:6-22 `InetAddresses.parse()` 静态类 | 零调用方（所有解析走 InetAddr.parseIPv4/parseIPv6 与 InetNetwork.parse） | 删类，保留 ParseException 与 InetAddr |
| 17 ✅ | AmneziaApp.ets:124-126 `getNetworkState()` | 零调用方 | 删方法（networkState 字段仍被 init 用） |
| 18 ✅ | NetworkState.ets:102-123 `unbindNetworkListener()` | 零调用方 | 可删（或留着，属于对称 API；倾向删） |
| 19 ✅ | InetEndpoint.ets:14-15、:69-77 `resolvedFlag`/`resolved`/`setResolved`/`getResolved` 中除 `toString` 外的部分 | 取决于 #2 的修法：若走"完整解析"则保留；若走"降级输出域名"则 getResolved/setResolved/lastResolution 全删，`toString` 的 bracket 判断改用 `InetAddr.parseIPv6(host) !== null` | 与 #2 联动（已按"完整解析"落定：四个成员被 resolveEndpoint 使用，保留；toString 加 parseIPv6 双保险） |

注意：`Peer.toString()` / `Interface.toString()` / `Config.toString()` 有调用链
（Peer.toString ← Interface.toString ← Config.toString，且 Peer.ets:91 被
TunnelDetail 无关；保留）。`InetEndpoint.equals`、`InetAddr.equals`、
`InetNetwork.equals` 保留（equals 链虽无 Map 用法，但 Port 文档价值 + 
InetNetwork.equals 被 equals 语义依赖——实际也零调用，可选删；建议保留）。

## 三、低优先级 —— 健壮性 / 一致性

### 20. ✅ Curve25519 无 RFC 7748 已知答案测试

- Config.test.ets 只测 parse/serialize/proxy round-trip + 生成密钥对的
  自洽（`KeyPair.fromBase64(priv).getPublicKey()` 与 generateKeyPair 一致），
  但**没有固定向量的 X25519 测试**。pack()/cswap/clamp 的 6 个修复全靠
  注释描述；一个已知答案（RFC 7748 §6.1 示例：scalar
  77076d...a2 → 公钥 8520f0...，共享密钥 4a5d9d...）能一锤定音。
- 顺带：测试里 `interface_proxy_generate_keypair` 已隐式覆盖 eval() 正确性
  （生成密钥后派生公钥一致），但两边都用同一个实现，无法发现共同 bug。
- 修法：Config.test.ets 加 `curve25519_rfc7748_known_answer` 用例
  （3 行代码 + 常量）。

  **✅ 已实现**（见 #30）：RFC 7748 §6.1 两条向量——scalar
  77076d...2c2a + u e5210f...a409 → 4a5d9d...1742，及 basepoint 标量乘
  8520f0...4e6a。

### 21. ✅ 硬编码字符串残留（TunnelEditor 为主）

| 位置 | 字符串 | 说明 |
|------|--------|------|
| TunnelEditor.ets:55 | placeholder `'Random'`（listenPort） | FIELD_SPECS 表 |
| TunnelEditor.ets:57 | placeholder `'Automatic'`（mtu） | 同上 |
| TunnelEditor.ets:372 | placeholder `'Name your tunnel'` | 名称输入框 |
| TunnelEditor.ets:407 | placeholder `'Generated'` | 公钥框 |
| TunnelEditor.ets:267 | `'Generate key failed: ' + ...` | 错误消息（可复用 ErrorMessages 或加 key） |
| TunnelEditor.ets:24-28 | `CardStyle` 硬编码色值 `#FFFFFFFF` 等 | **暗色主题 bug**：编辑器 peer 卡/分节头在 dark 模式下仍是白底黑字（其它页面都走 `$r('app.color.*')`）。注释自述"a plain string resolves against the active color qualifier"——这是错的，硬编码 hex 不随 qualifier 切换 |
| AddTunnels.ets:168 / TunnelDetail.ets:707 | placeholder `'tunnel1'` | 名称示例，可留 |
| AddTunnels.ets:195 | TextArea 配置模板 placeholder | 技术模板，可留 |
| TunnelDetail.ets:514 | `'rx: ' + ... + '  ·  tx: '` | 统计行，可留或加 key |

建议：新增 ~7 个 key（placeholder_random / placeholder_automatic /
placeholder_name_tunnel / placeholder_generated / generate_key_failed /
rx_prefix / tx_prefix），CardStyle 换成 `$r('app.color.surface')` 等（PeerEditorCard
里 5 处）。CardStyle 是暗色主题的实际可见 bug，优先级最高。

  **✅ 已实现**：CardStyle 三方法（bg/title/divider）改 `$r('app.color.*')`，
  7 处调用点换掉；FieldSpec/EditorField 的 placeholder 类型放宽为 ResourceStr；
  新增 7 key ×3 语言（placeholder_random / placeholder_automatic /
  placeholder_name_tunnel / placeholder_generated / generate_key_failed /
  stats_rx_tx / tunnel_already_exists，invalid_tunnel_name 已存在）；
  TunnelEditor/TunnelDetail 各加 `localizedNameError()` 把 TunnelManager 的
  英文 Error 映射回资源 key；TunnelDetail 统计行改走 stats_rx_tx（%1$s/%2$s）。

### 22. ✅ 端口号 parseInt 未校验范围（config 层）

- Interface.ets:162 `listenport` → `parseInt(value, 10)` 直接进
  `setListenPort`（有 0..65535 校验 ✓）；`mtu`/`jc`/`jmin`/... 同样进 builder
  校验 ✓。但 **InterfaceProxy.resolve()（InterfaceProxy.ets:227-235）与
  PeerProxy.resolve() 走的是同一条路**，NaN 会进 setListenPort 且
  `port < MIN || port > MAX` 对 NaN 恒 false → NaN 静默通过
  （`this.listenPort = NaN === 0 ? null : NaN` → NaN 存下）。
  触发：编辑器里 listenPort 输入 "abc"（InputType.Number 仍可能键入/粘贴）。
- 修法：setListenPort/setMtu/... 入口 `if (isNaN(port)) throw INVALID_VALUE`，
  或 resolve() 前过滤 NaN。影响面小但是一致性缺口。

  **✅ 已实现**：Interface.ets 全部 10 个数字 setter 的范围检查加
  `isNaN(x) ||` 前缀（NaN 不再恒过）。

### 23. ✅ TunnelEditor 无法增删 peer（功能直接删除）

- ConfigProxy.addPeer()/removePeer()（ConfigProxy.ets:41-60）零调用方：
  编辑器只渲染既有 peer（ForEach configProxy.peers），没有 Add/Remove 按钮。
  Android 原版的 peer 增删 UI 未移植。多 peer conf 只能整体替换。
  README 的 Remaining Work 可加一条；或者补 UI（工作量中等：按钮 +
  PeerEditorCard 删除回调 + addPeer 后 notifyPeerList 已有）。

  **✅ 已按"直接删除"处理**（2026-12-17 用户指令）：
  - ConfigProxy：删 `addPeer()`/`removePeer()`、`peerListListeners` 字段、
    `addPeerListListener`/`removePeerListListener`/`notifyPeerList`；
  - PeerProxy：删 `peerListListener` 字段、`totalPeers` 字段、
    `setTotalPeers()`；bind/unbind 不再注册/移除 peer-list 监听；
    `calculateAllowedIpsState()` 去掉 `totalPeers===1` 门（原 totalPeers 恒
    0 → capability 恒 INVALID → 排除私网 IP 开关恒禁用，删除后行为一致）；
  - PeerProxyOwner 接口：删两个 peer-list 监听成员（DNS 监听保留——
    TunnelEditor:546 的 ownerConfigProxy 检查不受影响）；
  - 测试：`config_proxy_add_peer` 改为 `config_proxy_peer_roundtrip`
    （parse 单 peer conf → ConfigProxy → resolve 回读）。
  - 行为：多 peer conf 仍可解析/编辑（ForEach 渲染既有 peer），但编辑器
    不能增删 peer。

### 24. ObservableTunnel.getConfig() 机会式拉取的重复触发（未处理，低价值）

- ObservableTunnel.ets:46-52：config 为 null 时每次调用都 fire-and-forget
  `getTunnelConfig`。TunnelDetail 的 1s 统计循环里 `renderStats()` 不碰
  config（renderStats 用 this.config），但 `TunnelManager.setTunnelState`
  → `getConfigAsync()`（:118-120）在 null 时走 manager 拉取——正常。
  真正的重复点：Index 列表项每次 notify 都重新渲染，若 config 仍为 null
  （枚举时 config=null，:152 addToList 传 null），每次渲染都触发一次
  store 读。影响小（磁盘读、无写竞争），但可以在 addToList 时同步加载
  config（enumerate 后对每个 name `configStore.load`）消掉整个分支。
  低优先级。

### 25. ✅ `setConfigAsync` 的 `this.tunnelConfig!` 非空断言

- ObservableTunnel.ets:126：`return this.tunnelConfig!` —— 若 config 从未
  设置过（null）且传入 config 与 null 不同 → 走 manager.setTunnelConfig
  （正常）；相等分支（`config === this.tunnelConfig` 且都为 null？不可能，
  参数非空）……实际安全，但 `!` 断言在 ArkTS lint 下是警告源。
  改为显式 null 检查返回。极低优先级。

  **✅ 已实现**：改为 `const current = this.tunnelConfig; return current !== null ? current : config;`

### 26. TunnelManager 错误消息未本地化（部分处理）

- TunnelManager.ets:78、:81、:200、:203：`'Invalid tunnel name'`、
  `` `Tunnel "${name}" already exists` `` 是裸 Error，ErrorMessages 走
  plain-Error 分支直接显示原文（英文）。AddTunnels/TunnelEditor 在 UI 层
  先检查了（isTunnelNameInvalid + str()），所以只有 rename 冲突、
  manager 层二次检查命中时才露出。低优先级：可加 `tunnel_already_exists`
  key + BackendException，或保持现状（英文兜底可接受）。

  **✅ 页面层已映射**：TunnelEditor/TunnelDetail 各加 `localizedNameError(e)`
  把 `'Tunnel "x" already exists'` / `'Invalid tunnel name'` 映射到
  tunnel_already_exists / invalid_tunnel_name 资源 key（%s 替换）。
  TunnelManager 本体保持裸 Error（英文兜底可接受），未引入 BackendException。

## 四、配置 / 清单

### 27. ✅ module.json5 权限与注释不符

- GoBackend.ets:871 注释说 MANAGE_SETTINGS "already declared in module.json5"，
  但 module.json5:14-21 只声明了 GET_NETWORK_INFO + INTERNET。
  `settings.setValue`（4 参 form）实际是 normal 级、免权限（文档：
  MANAGE_SETTINGS 只用于带 domainName 的 6 参形式），所以**运行时不炸**，
  但注释在撒谎、构建也报过 MANAGE_SETTINGS 相关警告。
  修法：删注释里的 "already declared" 措辞，或补声明（system_basic，
  普通应用装了也没用——倾向删注释）。
- AmneziaApp.ets:104-105 注释提到 ACCESS_NETWORK_STATE（GET_NETWORK_INFO
  的旧名），同样只是注释。

  **✅ 已按删注释处理**：GoBackend.writeVpnAuthorizedSetting 注释重写
  （4 参形式写自身 bundle 条目免权限，MANAGE_SETTINGS 仅 6 参 domain 形式、
  system_basic 不声明）；AmneziaApp 注释去掉 ACCESS_NETWORK_STATE 旧名。
  构建警告仍在（hvigor 按 API d.ts 标注提示 MANAGE_SETTINGS），属已知项。

### 28. ✅ backup_config.json 无 include 路径

- EntryBackupAbility 只有日志；backup_config.json 的 restorationConfigs
  没有 `include` 数组 → tunnels/ 目录（filesDir）与 settings 偏好都不在
  备份范围。Android 原版靠 auto-restore 的 default include（filesDir 默认
  会备）。当前形态 = 空壳 backup ability。修法：include `filesDir`
  （或显式 tunnels/）+ `databaseDir`；或干脆删掉 EntryBackupAbility +
  extensionAbilities 条目（18 行死代码 + 1 个清单项）。二选一，倾向前者
  （系统要求 backup type 时必须有个 ability？不必须——删掉合法）。

  **✅ 已按"加 include"处理**：restorationConfigs[0] 加
  `["files/tunnels", "files/preferences"]`。

### 29. ✅ obfuscation 规则存在但未启用

- entry/build-profile.json5:19-33：release buildOptionSet 带
  `obfuscation.ruleOptions.enable: false` + obfuscation-rules.txt。
  要么启用（需验证 NAPI 导出名、@Entry 页面名不被混淆——页面名靠
  main_pages.json 反射，hvigor 默认保留 @Entry），要么删掉整段。
  低优先级（release 才生效）。

  **✅ 已按"删掉"处理**：buildOptionSet 整段 + obfuscation-rules.txt
  删除（规则只有 4 条 enable-* 且无 keep 列表，启用需重新梳理；release
  混淆收益当前不明确）。

## 五、测试 / 质量

### 30. ✅ ohosTest 覆盖面

- 现有：Config.test（parse ×3 + proxy ×4）。List.test 只是注册。
- 缺口（按价值排序）：
  1. RFC 7748 已知答案（见 #20）；
  2. `Key.fromHex/fromBase64` 的坏输入分支（KeyFormatException 各类型——
     ErrorMessages 依赖这些 message 前缀，改动它们会静默破坏错误文案）；
  3. `InetEndpoint.parse` 边界（bracket IPv6、无端口、>65535）；
  4. `Attribute.parse/split`（注释剥离、逗号空格）；
  5. ErrorMessages.formatArgs 的 %1$s/%s 两种形态。
- 建议至少补 #20（一行向量）+ #2（KeyFormatException 回归）。

  **✅ 已实现**：Config.test.ets 新增 Curve25519 describe（RFC 7748 两条
  向量）+ KeyFormats describe（坏 base64 长度/内容、hex 往返、坏 hex 内容
  共 4 条，断言 KeyFormatException: 前缀——ErrorMessages 依赖的 message
  契约锁住）。建议列表 #3/#4/#5 未补。

### 31. 🔧 自动重连移除（新增，2026-12-17 用户指令）

- 需求：删掉 watchdog 自动重连功能。原实现：`onExtensionDead()` 标记 DOWN
  后经 TunnelManager.setTunnelState 自动重拉 UP，`WATCHDOG_RECONNECT_MAX=2`
  预算 + `WATCHDOG_WINDOW_MS` 10 分钟窗口防循环。
- 已删：`WATCHDOG_RECONNECT_MAX`/`WATCHDOG_WINDOW_MS` 常量、
  `watchdogReconnects`/`watchdogWindowStart` 字段、onExtensionDead 的重连
  分支（改为标记 DOWN + notifyTunnelsChanged + statusCallback.onStatusChanged
  （false），与 CODE_ERROR 路径对齐）、startLivenessPolling 的簿记重置、
  相关注释（EXT_MEMORY_LIMIT_KIB / setStateInternal / establishVpnTunnel /
  CODE_ERROR 分支 / Settings 开发者说明）、README config-flow 第 5 条。
- 保留：watchdog 存活检测 + 内存阈值检测（发现即标记 DOWN，重连为手动）、
  `WATCHDOG_FAILURE_THRESHOLD`（防 /proc 误判）、TunnelHandoff（扩展侧创建
  结果交接，与重连无关）、bringUp 的 isVpnExtensionAlive 预清理（防 2203002）。
- 行为变化：:vpn 进程被系统杀死或超内存后隧道显示离线，需用户手动重连
  （原自动重连最多 2 次）。

## 六、建议动手顺序

1. ✅ **#1 connectId 过滤**（1 行，风险最低收益最高——当前唯一能造成
   "隧道在跑 UI 显示离线"的竞态）。
2. ✅ **#3 2203002 重试上限**（~5 行）。
3. ✅ **#5-#12 死代码清理**（接口成员 + 8 个字段/方法 + 4 条 trace 日志；
   全部零调用方，一次 patch 完成，构建验证）。
4. ✅ **#21 CardStyle 换资源色**（暗色主题可见 bug）+ 5 个 placeholder/错误
   消息本地化（新增 7 key ×3 语言）。
5. ✅ **#2 端点解析**（先实机确认 libwg-go 是否吃域名 → 决定完整实现 or
   降级输出；这是 Remaining Work 里最大的功能项）。
6. ✅ **#20 + #30 RFC 7748 向量测试**（给 #2 的 CSPRNG 和 Curve 改动兜底）。
7. ✅ **#4 actionInFlight**（需要想清楚排队语义，放最后）。
8. ✅ 其余（#13-#19 死代码尾巴、#22 NaN、#26-#29 配置）随手清。
9. ✅ **#31 自动重连移除**（用户指令，2026-12-17）。
10. ✅ **#23 peer 增删功能删除**（用户指令，2026-12-17：不补 UI，直接删掉
    ConfigProxy/PeerProxy 的 peer 增删方法与 peer-list 监听机制）。

## 附：本轮验证为"存活"的易误删项

- `toAwgQuickString`（FileConfigStore.writeConfigFile :68 落盘格式）
- `InetAddr.equals`（InetNetwork.equals :60 调用）
- `Statistics.isStale()`（ObservableTunnel :56、:131）
- `getRunningTunnelNames`（TunnelManager :141、:180）
- `InterfaceProxy.dnsListeners` + `addDnsListener`（PeerProxy.bind :127-128
  排除私网 IP 联动）
- `ConfigProxy.addPeerListListener`（PeerProxy.setTotalPeers）
- `Attribute.parse/split/join`（config 层核心）
- `Key.toHex()`（GoBackend stats 键 + userspace 串）
- `VpnConfigStore.saveStateCode`（被扩展端 publishState 调用；配对的
  `loadStateCode`（VpnExtensionBridge.ets:292）与 `TunnelHandoff.turnOnHandle`
  （:325）均零调用/只写不读——forensics 残留，可留可删，倾向删 load 侧）
- `GoBackend.parseLastHandshake`（status job :323 用）
- `NetworkState.getCurrentNetworkType/isConnected`（零调用但属对称查询
  API；保留）
