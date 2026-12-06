# NeonOcean V3.2 — iOS implementation ledger

更新时间：2026-12-06

本文件记录 iOS 对齐树莓派 V3.2 后的真实落地状态。树莓派是生态、世界、科学资料、MESH、智能与通知队列的权威所有者；iOS 只负责选择、观察、展示、注册通知和发起已有的显式事务。

## 对齐基线

| 端 | 当前基线 |
|---|---|
| Raspberry | `506f9706`（包含 V3.2 Pi ledger 的最新提交） |
| iOS 起始 | `94966c9` |
| iOS 本轮范围 | 协议/状态模型、五大洋选择与进度、科学资料、MESH 观察、智能解释、产品详情、通知订阅注册、测试与本地化 |
| 明确不在本轮 | NEON-INSTALL、NEON-RELEASE、Android、OTA 发布、APNs provider 凭据 |

## 已落地

### 协议与安全边界

- `NODeviceCommand` 已接入树莓派 V3.2 的 Science、SciencePack、MESH、Intelligence、Product、Notify 只读查询，并为每个查询绑定声明能力。
- `NOPlanV3.swift` 提供严格、有限集合、`Sendable` 的响应模型；证据、候选资料和智能解释使用受限 JSON 值，不使用 `[String: Any]`。
- 所有新增投影校验 `ecologyWrites == false`；隐私投影拒绝硬件资料、精确定位和私有文件上传声明。
- `NOWorlds.Listing` 已对齐 `universeV1` 五大洋投影。
- `NOWorlds.Command` 已对齐 `universe_initialize` 与 `universe_retry` 的精确字段、修订号和 UUID 小写约束。
- `NOSceneCommand` 与 `NODeviceSession` 已接入 APNs 订阅注册：仅在用户授权、已有 APNs token、当前世界和当前连接 generation 同时成立时发送；树莓派只保存 endpoint digest。

### iOS 业务界面

- Worlds 页面显示五大洋状态、完成进度、当前权威错误。
- 首次需要选择时，用户可以选择 Pacific、Atlantic、Indian、Arctic、Southern；选择由 Pi 负责后续世界初始化。
- 阻塞状态提供显式重试，查询和重试都带当前 Worlds revision，不自动重放不确定写入。
- Settings 新增 Ocean Platform 页面，展示世界/隐私、科学来源与候选资料、SciencePack、MESH 节点与内容、智能状态、通知队列和本地诊断。
- Platform 页面提供通知授权与当前世界订阅注册入口；不展示 APNs 原始 token，不上传其他硬件资料。
- 英文、简体中文、繁体中文均已加入 V3.2 页面文案和五大洋名称。

### iOS 端完整入口

- Science：在线知识查询、候选资料/证据投影、离线缓存、筛选、详情和安全的 HTTPS 来源跳转。
- Intelligence：生物搜索、单体 profile、跨物种 compare，以及从生物详情进入的 explain 证据页面。
- Product：备份 manifest、生命护照、实验预览和诊断投影均有只读详情页；不会把 Pi 的服务端账本误当成手机可写数据。
- MESH：节点、内容、签名内容和 peer reconcile 均有观察页；当前 Pi 未返回可用于安全写入的 `revision`，因此 iOS 不伪造配置开关，也不发送未经确认的 `mesh_configure`。
- Notify：APNs 授权/token/环境检查、订阅注册、事件分类和点击后的深链路页面已经接通。

## iOS 剩余量（严格口径）

V3.2 文档的 340 条是全系统任务量，包含树莓派权威引擎、MESH 传输、APNs provider 和发布/安装范围，不能全部算作 iOS 代码任务。以当前树莓派 `506f9706` 暴露的 capability surface 为边界：

| 项目 | 数量/状态 |
|---|---|
| 需要继续编写的 iOS 核心功能入口 | **0 个已识别缺口** |
| 已覆盖的 iOS V3.2 能力组 | **7/7**：FOUNDATION、UNIVERSE、SCIENCE、MESH、INTELLIGENCE、PRODUCT、NOTIFY |
| 仍需完成的 iOS 闭环门禁 | **4 类**：完整 Xcode build/test、iPhone↔Pi 真机事务与断线恢复、MESH 真实传输、APNs provider/真实送达 |
| 明确不计入本轮 iOS 剩余 | NEON-INSTALL、NEON-RELEASE、Android、OTA 发布 |

因此，当前结论是：**iOS 源码层属于 iOS 的 V3.2 入口已经一次性补齐；剩余不是待继续堆 UI 的任务，而是 4 类必须依赖 Xcode/真实设备/树莓派传输和 APNs 外部环境的验收门禁。** 在这些门禁完成前，不把整个系统宣称为 100% 业务验收完成。

## 本轮性能与加载优化

- 主生物列表与陪伴相册使用协议允许的最大单页 20 条，进入页面后自动连续读取同一快照的剩余页；正常情况下不再显示“下一页”按钮，最多只保留 100 条有界数据。
- 事件、领地、关系和个体历史不做无界一次性加载：首屏自动读取，用户接近底部时通过基础滚动回调自动请求下一页；手动分页按钮仍保留为无障碍和异常恢复入口。
- 完整观察名册、谱系子代列表也接入同一触底加载机制，保留上一页/刷新入口，避免把大名册一次性构造成大量 UIKit 控件。
- 生态列表的远程批次由 10 条提升到 20 条，事件尾部探针仍保持 1 条，避免为了确定总数而提前传输整段历史。
- `NODeviceSession` 继续保持单飞请求和 generation/world 栅栏；批量加载只串行占用同一 transaction lane，并在页间让出主线程，不并发轰击树莓派。
- 基础页面滚动仍交给 PTools 处理大标题过渡；iOS 只增加接近底部的预取回调，不改变原有导航和安全区域布局。

## 当前完成度与剩余验收

| 计划组 | iOS 当前状态 |
|---|---|
| FOUNDATION-016～020 | iOS 协议并发/恢复边界、严格模型、目标成员、测试已落地；完整 Xcode/真机验收待环境恢复 |
| UNIVERSE-006～010、036～040 | 五大洋投影、选择、进度、重试、既有定位推荐已落地；真实 Pi 长事务和断线恢复待真机验收 |
| SCIENCE-061、075～080 | 在线知识、候选/证据、离线缓存、筛选、详情和来源跳转已落地；Pi 的资料抓取/审核/签名仍属 Pi 权威侧 |
| MESH-071～080 | 状态、节点、内容、签名内容和 reconcile 观察页已落地；真实传输仍按 Pi 的 `transport_pending` 语义保持关闭 |
| INTELLIGENCE-051～060 | 状态、profile、compare、explain 和儿童可读解释入口已落地；真实智能引擎一致性和长时间运行仍属 Pi 验收 |
| PRODUCT-001～040 | 隐私、诊断、备份 manifest、life passport、experiment preview 及专用只读详情页已落地；恢复写入仍必须由 Pi 权威事务完成 |
| NOTIFY-011～020 | 权限、token、脱敏订阅注册、事件分类、深链路和本地化已落地；APNs provider 外部配置与真实送达待部署环境验收 |

## 验证记录

- `Scripts/validate_target_membership.py`：通过，iOS 与测试目标共 85 个 Swift 文件均已登记。
- `git diff --check`：通过。
- Swift parser：新增协议、Worlds、Platform 页面和测试通过。
- Swift simulator SDK 类型检查：应用源通过；测试源在本机 XCTest simulator module 下通过。
- 完整 `xcodebuild` 尚未完成：本机 Xcode CoreSimulator 服务异常，且依赖仓库在当前环境无法解析 `github.com`；这不是本轮代码通过的替代物。
- 尚未宣称树莓派真机、iPhone 真机、APNs 送达或五大洋长事务验收通过。
- 本轮改动尚未提交 Git：当前执行环境对仓库 `.git` 索引不可写；代码和文档均保留在工作区，待可写环境直接提交到 iOS `main`。

下一步不再扩展 iOS 业务入口，直接进入上述 4 类外部验收门禁；若真实 Pi 在后续暴露新的协议字段或错误码，再以兼容补丁对齐，不在 iOS 端臆造树莓派尚未提供的能力。
