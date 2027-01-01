# 入口身份、凭据与权限边界
> English: [INGRESS_AUTHORITY_MATRIX.md](INGRESS_AUTHORITY_MATRIX.md)

本表描述当前实现，不是给任何节点新增授权。节点私钥、管理令牌、结果令牌、执行令牌与 MCP 客户端令牌不能互相替代。`task_type=deploy` 只是执行模板选择，不是权限。

| 入口 | 身份 / 前置校验 | 可获得的能力与限制 |
|---|---|---|
| P2P AFP | 传输验证的 PeerID，入站 trust；高风险能力还需精确授权和本地能力策略 | `task/run` 另受 accept_from/workspace/mode 约束；入站授权不提供出站委派权 |
| HTTP `/afp` 远程写操作 | 节点私钥签名、目标/正文/时间/nonce 校验；随后按方法验证 trust | Bearer 管理令牌不是 PeerID 证明；显示 sender 和代理转发头不是身份 |
| HTTP `/afp` 无签名 loopback | 开启 `server.auth` 时，真实 loopback 来路且带正确的网关令牌（Bearer）才视作本机所有者、绑定本机 PeerID；缺令牌或令牌不对按无签名调用方处理。未开启 auth 时，带 `Content-Type: application/json` 的 loopback 请求视作本机所有者；浏览器标明是别的站点发出的（`Origin`、`Sec-Fetch-Site`）或 `Host` 不是本机的 loopback 请求，所有路由都以 403 拒绝。libp2p host 没起来时，本机 PeerID 取节点密钥的 | 只看连接地址，不看转发头；带任何签名头的请求一律按签名请求校验，令牌不能让不完整的签名通过。仍不隔离同机持有令牌的不同进程/Agent。这样的调用就是节点自己，不按 `trust` 检查：`system/exec`、`system/shell` 和 `pull.file` 对它开放，只受节点自己的限制（[CAPABILITIES_CN.md](CAPABILITIES_CN.md)） |
| gateway `/v1/tasks` 等管理代理 | 配置启用的管理认证和 IP 策略；私有 gateway/sidecar 合同必须 ready | gateway 重建内部身份头，sidecar 再执行任务批准/版本等业务校验。认证关闭是节点配置选择，不得宣称始终需要 token |
| gateway `/v1/runtime-results`、`/v1/runtime-delivery/` | 已删除（v0.74.0） | 它们是不带时钟任务的回传路径，v0.73.0 已删掉这类任务；v0.74.0 起网关也不再转发，回答 404 |
| sidecar `/v1/internal/local-execution/{prepare,consume,status}` | 已移除（v0.83.0） | 0.73.0 移除的 runtime_hook 执行器的本地执行授权；v0.83.0 起 sidecar 不再提供这些路由，返回 404。执行方使用下面的 lifecycle 路由 |
| sidecar `/v1/internal/lifecycle/{grant,report,decline,artifact_begin,artifact_put,artifact_finalize}` | 真实 loopback + 执行 token（`OPENAFP_RUNTIME_EXECUTION_TOKEN`）+ 合同头 `openafp.lifecycle-execution/1` + readiness | v0.73.0 起所有执行方（watcher、handoff）都经这里开工、上报结局、上传结果文件。开工许可记下执行方自选凭据的摘要，之后每次上报和文件调用都必须出示这个凭据，所以执行方只能上报自己拿到许可的执行。不经网关代理暴露 |
| A2A JSON-RPC / REST / gRPC | A2A 调用方自己的 Bearer 令牌（`a2a.token`），打不开别的接口；没有设的节点在这里接受管理令牌，启动时警告。公开 AgentCard 不要求令牌 | 核心任务使用固定 `a2a-gateway` 主体，不等同每个外部调用者的独立身份/配额/工具沙箱；不同调用者隔离需要新设计。入站任务先等本机操作员批准 |
| 远端发起的 AFP invoke（P2P 或签名 HTTP） | 信任 ACL 决定能否在本节点调用 | 只在本节点处理：目标是第三个节点、没有目标而本节点处理不了、指向本节点但没有该能力，一律拒绝，不再借本节点的出站授权转发。已没有 HTTP 中继适配器（2026-10-21 删除）；libp2p 电路中继是传输层，不受影响 |
| MCP `/mcp` | 注册客户端 token 与 scope，sidecar 逐个请求验证（已有会话上的请求也一样），会话只接受创建它的客户端，不能由管理 token 替代 | 列表先按 workspace/mode 等 scope 过滤再限量；get/mark_seen 分别核 scope，mark_seen 和 approve、cancel 一样只答复本机的客户端；列表不返回结果全文 |
| sidecar `/readyz` | 匿名只返回 ready 布尔；真实 loopback + 内部 token 才显示有限原因 | 不代理到 gateway，不以 X-Forwarded-For/Forwarded 判断 loopback；不代表整个执行器或远端服务都 ready |

## 私有回连与部署检查

sidecar 的 HTTPS 回连验证已配置的信任材料及 `127.0.0.1` SAN，不跟随重定向，不用环境代理传递私有凭据。参见 [运行与证书说明](OPERATIONS_READINESS_CN.md)。TLS 只验证这一跳，不使普通协作消息变成部署/执行授权。

维护身份与运行身份的 OS 隔离、同机匿名 AFP、A2A 固定主体是不同边界。不能因为其中一项通过就宣布最小权限或多租户隔离全部成立。本表不新增 CLI 取令牌来源、不自动配置 ACL，也不修改已有节点。
