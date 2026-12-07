# 驭见（YUJIAN）自托管部署仓库

> 本仓库仅提供 **驭见（YUJIAN）** 个人自托管部署编排、NAS / Tailscale / 轻量云使用文档、出站网络白名单与镜像校验清单。
> 服务端镜像采用闭源专有个人非商用许可分发，详见 [PROPRIETARY-IMAGE-LICENSE.md](./PROPRIETARY-IMAGE-LICENSE.md)。

## 项目定位

**驭见（YUJIAN）** 是一套面向新能源车主的个人自托管车辆数据看板与记录工具：

- **100% 个人自托管**：所有行程、能耗、充电、车况快照与凭据均保存在您自己的 NAS 或云主机数据库中，开发者不接触、不托管、不采集任何用户数据。
- **Rust 极致精简服务端**：单二进制多架构容器（`linux/amd64` + `linux/arm64`），搭配 PostgreSQL 16 双容器部署，内嵌响应式「车主网页版」。
- **零侵入只读设计**：仅用于只读数据记录与个人数据分析，不包含任何远程控车或第三方图像采集能力。
- **原生 iOS 客户端配合**：在车主网页版生成一次性配对二维码，iPhone 扫码即可通过个人访问令牌（PAT）与离线 Apple `App Attest` 安全连接您的私有实例。

## 快速开始

### 方式一：一键交互部署脚本（推荐，1 分钟完成）

适用于 Linux 云主机与开启 SSH 的家用 NAS（飞牛 fnOS / 群晖 / 绿联 / 极空间 / 威联通），自动生成高强度数据库密码与 32 字节加密主密钥、支持国内阿里云 ACR / GHCR 切换及 Caddy 自动 HTTPS：

```bash
curl -fSsL 'https://raw.githubusercontent.com/edisonluc/YUJIAN/main/scripts/install.sh' | bash
```

> 若当前用户无 Docker 权限，请改用 `| sudo bash`。再次运行同一命令可安全升级（严格保留 `.env` 中的加密主密钥与数据卷）或一键热备份数据库。

### 方式二：手动 Docker Compose 部署

#### 1. 下载部署模板

```bash
git clone https://github.com/edisonluc/YUJIAN.git
cd YUJIAN/deploy
cp .env.example .env
```

### 2. 配置环境变量

编辑 `.env`，至少修改以下两项强随机值（可用 `openssl rand -base64 32` 生成）：

- `POSTGRES_PASSWORD`：PostgreSQL 16 数据库密码
- `YUJIAN_MASTER_KEY`：32 字节 Base64 凭据加密主密钥（请妥善离线备份，丢失后无法解密已存凭据）

国内 NAS 网络环境可在 `.env` 中将 `YUJIAN_IMAGE` 切换为阿里云 ACR 镜像地址。

### 3. 启动双容器服务

```bash
# 家用 NAS / 局域网 / Tailscale 场景（推荐，¥0 成本）
docker compose up -d

# 公网轻量云 + Caddy 自动 HTTPS 场景
docker compose -f docker-compose.yml -f docker-compose.caddy.yml up -d
```

### 4. 初始化与配对

1. 浏览器访问 `http://<宿主机IP>:7078`（若修改了 `YUJIAN_PORT` 则使用对应端口，或访问已配置的 HTTPS 域名），按三步初始化向导设置实例访问密码并连接车辆数据源。
2. 在向导第 3 步或「设置 → iOS 客户端配对中心」签发 PAT 并展示配对二维码。
3. 打开「驭见」iOS 客户端，扫码即可连接您的私有自托管服务。

## 目录索引

- [scripts/install.sh](./scripts/install.sh) — 一键交互式部署、安全升级、热备份与卸载脚本
- [deploy/docker-compose.yml](./deploy/docker-compose.yml) — 标准双容器编排（`yujian-server` + `postgres:16-alpine`）
- [deploy/docker-compose.caddy.yml](./deploy/docker-compose.caddy.yml) — 公网自动 HTTPS 扩展编排
- [deploy/.env.example](./deploy/.env.example) — 环境变量配置样例
- [docs/nas-deployment.md](./docs/nas-deployment.md) — 飞牛 fnOS / 群晖 / 极空间 / 威联通 + Tailscale 零成本教程
- [docs/outbound-allowlist.md](./docs/outbound-allowlist.md) — 容器出站网络白名单与零遥测审计指南
- [PRIVACY.md](./PRIVACY.md) — 隐私政策（iOS 客户端与自托管服务端）
- [SUPPORT.md](./SUPPORT.md) — 技术支持与配对排障指南
- [TERMS.md](./TERMS.md) — 用户服务协议与免责声明
- [SECURITY.md](./SECURITY.md) — 安全模型、漏洞反馈与数据备份建议
- [PROPRIETARY-IMAGE-LICENSE.md](./PROPRIETARY-IMAGE-LICENSE.md) — 镜像专有个人非商用许可协议

## 免责声明

「驭见（YUJIAN）」为独立个人开源/自托管工具项目，与任何汽车制造商或车企品牌均无官方隶属、授权或合作关系。
