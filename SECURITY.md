# 安全说明（Security Policy）

## 核心安全设计

1. **双通道鉴权严格隔离**
   - **车主网页版（`/`）**：使用 `HttpOnly; SameSite=Strict` 会话 Cookie 与 `X-CSRF-Token`，支持强密码（Argon2id）与可选 TOTP 二次验证；仅网页版允许配置本地数据源、签发与吊销 PAT 令牌。
   - **iOS 客户端**：仅通过个人访问令牌（`Authorization: Bearer yj_pat_*`）及离线 Apple `App Attest` 硬件密钥断言访问只读业务接口，对数据源管理与令牌管理接口一律返回 `403 FORBIDDEN`。
2. **双层信封加密与内存清零**
   - 敏感凭据使用随机 DEK + `AES-256-GCM` + 结构化 AAD 双层加密存储，主密钥（`YUJIAN_MASTER_KEY`）仅驻留运行环境，明文凭据离开作用域即自动内存清零。
3. **离线防仿冒验证**
   - 容器内置 Apple App Attest Root CA，在本地离线验证客户端硬件证书链、签名计数单调递增与官方 Bundle 绑定，**零回调开发者服务器**。
4. **零控车与只读边界**
   - 服务端不包含任何写控车接口或停车影像抓取接口。

## 部署安全建议

- 优先通过 **Tailscale / ZeroTier** 或纯局域网访问您的自托管容器，尽量避免直接暴露明文 HTTP 到公网。
- 如需公网访问，请务必配合 `docker-compose.caddy.yml` 或反向代理启用 HTTPS（TLS 1.2+），并设置 `YUJIAN_SECURE_COOKIE=true`。
- 定期备份 PostgreSQL 16 数据卷与 `.env` 中的 `YUJIAN_MASTER_KEY`（两者分开妥善保管）。

## 安全漏洞反馈

如发现潜在安全漏洞，请勿在公开 Issue 中披露复现细节，请通过 GitHub Security Advisory（Private Vulnerability Reporting）联系维护者。
