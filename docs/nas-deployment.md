# 零成本自托管部署指南（家用 NAS + Tailscale / 轻量云）

本指南帮助您在 **飞牛 fnOS、群晖 Synology、极空间、威联通 QNAP** 或 **任意 Linux 主机** 上，3 分钟完成「驭见（YUJIAN）」双容器部署（`yujian-server` + `postgres:16-alpine`）。

## 方案对比

| 场景 | 年成本 | 适用人群 |
| :--- | :---: | :--- |
| **家用 NAS + Tailscale（推荐）** | **¥0** | 已有家用 NAS，无需公网 IP 与域名，手机开 Tailscale 即点对点加密访问 |
| **纯局域网部署** | **¥0** | 仅回家连接 Wi-Fi 同步，外出在 iOS 本地查看缓存或浏览演示看板 |
| **轻量云服务器 + Caddy 自动 HTTPS** | 约 ¥60–100 | 不希望在手机安装组网客户端，拥有独立域名直连 |

## 一键部署脚本（Linux / NAS SSH 推荐）

如果您的 Linux 云主机或 NAS 已开启 SSH，执行一条命令即可自动完成密钥生成、国内镜像源选择与双容器启动：

```bash
curl -fSsL 'https://raw.githubusercontent.com/edisonluc/YUJIAN/main/scripts/install.sh' | bash
```

- 如需 `sudo` 权限操作 Docker，改为 `| sudo bash`。
- 脚本内置「家用 NAS / Tailscale 端口模式」与「公网 Caddy 自动 HTTPS 模式」切换，支持后续一键 `--upgrade`（不覆盖主密钥）与 `--backup`。

## 通用前置准备（手动编排方式）

1. 生成主密钥与数据库密码（任选终端执行）：
   ```bash
   openssl rand -base64 32   # 填入 YUJIAN_MASTER_KEY
   openssl rand -hex 24      # 填入 POSTGRES_PASSWORD
   ```
2. 国内网络加速提示：若拉取 `ghcr.io` 较慢，请将 `.env` 中的 `YUJIAN_IMAGE` 替换为阿里云 ACR 镜像地址。

## 一、飞牛 fnOS（Docker Compose）

1. 打开「文件管理」，新建目录 `/vol1/1000/docker/yujian`。
2. 打开「Docker → Compose → 新增项目」，项目名填 `yujian`，路径选择上述目录。
3. 粘贴 [docker-compose.yml](../deploy/docker-compose.yml) 内容，并在同目录创建 `.env`（参考 [.env.example](../deploy/.env.example)）。
4. 点击「构建并启动」，等待 `yujian-postgres` 与 `yujian-server` 均显示运行中，浏览器打开 `http://<NAS局域网IP>:7078`。

## 二、群晖 Synology（Container Manager）

1. 在 File Station 新建 `/docker/yujian`，上传 `docker-compose.yml` 与编辑后的 `.env`。
2. 打开 **Container Manager → 项目 → 新增**，选择 `/docker/yujian` 并勾选自动识别 `docker-compose.yml`。
3. 构建完成后访问 `http://<群晖IP>:7078`。

## 三、极空间 / 威联通（Container Station）

- **极空间**：在 Docker Compose 导入 `docker-compose.yml`，在环境变量面板填入 `POSTGRES_PASSWORD` 与 `YUJIAN_MASTER_KEY` 后启动。
- **威联通**：打开 Container Station → 应用程序 → 创建，粘贴 `docker-compose.yml` 与对应环境变量即可。

## 四、配合 Tailscale 实现 ¥0 异地安全直连

1. 在 NAS 应用商店（或宿主机 Linux）安装并登录 **Tailscale**，记下 NAS 的 Tailscale 内网 IP（形如 `100.x.y.z`）或 MagicDNS 域名。
2. 在 iPhone App Store 安装 **Tailscale** 并登录同一账号。
3. 在 `.env` 中设置 `YUJIAN_PUBLIC_BASE_URL=http://100.x.y.z:7078`（或开启 Tailscale Serve 获得 `https://<node>.ts.net`）。
4. 浏览器打开车主网页版 → 「设置 → iOS 客户端配对中心」生成配对二维码，iPhone 打开「驭见」App 扫码即可随时安全同步。

## 五、公网轻量云 + Caddy 自动 HTTPS

1. 将域名 A 记录解析至云主机公网 IP，安全组放行 `80` 与 `443` 端口（无需对公网放行 `7078`）。
2. 在 `.env` 中配置 `YUJIAN_DOMAIN=car.yourdomain.com` 与 `YUJIAN_PUBLIC_BASE_URL=https://car.yourdomain.com`。
3. 启动服务：
   ```bash
   docker compose -f docker-compose.yml -f docker-compose.caddy.yml up -d
   ```
4. Caddy 将自动申请并续签 Let's Encrypt HTTPS 证书。

## 六、备份与恢复

```bash
# 逻辑热备份 PostgreSQL 16 数据库
docker exec yujian-postgres pg_dump -U yujian -Fc yujian > yujian-backup-$(date +%Y%m%d).dump

# 恢复备份
docker exec -i yujian-postgres pg_restore -U yujian -d yujian --clean --if-exists < yujian-backup-20261123.dump
```

> 请将数据库备份文件与 `.env` 中的 `YUJIAN_MASTER_KEY` 分开异地保存。
