#!/usr/bin/env bash
# ==============================================================================
# 驭见（YUJIAN）一键自托管部署脚本
# ------------------------------------------------------------------------------
# 用法示例：
#   curl -fSsL 'https://raw.githubusercontent.com/edisonluc/YUJIAN/main/scripts/install.sh' | bash
#   curl -fSsL 'https://yujian.example.com/scripts/install.sh' | bash
#
# 支持能力：
#   - 交互式一键部署（家用 NAS / 局域网 / Tailscale 端口模式 & 公网 Caddy 自动 HTTPS 模式）
#   - 国内镜像源切换（阿里云 ACR / GitHub GHCR / 自定义镜像加速前缀）
#   - 强随机密钥自动生成（32 字节 Base64 YUJIAN_MASTER_KEY + 随机 POSTGRES_PASSWORD，chmod 600）
#   - 重复执行安全升级（严格保留已有 .env 密钥与数据卷，绝不覆盖）
#   - 一键数据库逻辑热备份、状态巡检、卸载与 --dry-run / --non-interactive 模式
# ==============================================================================

set -euo pipefail

SCRIPT_VERSION="1.0.0"
DEFAULT_ACR_IMAGE="registry.cn-hangzhou.aliyuncs.com/edisonluc/yujian-server:latest"
DEFAULT_GHCR_IMAGE="ghcr.io/edisonluc/yujian-server:latest"
DEFAULT_PG_IMAGE="postgres:16-alpine"
# 可选 HTTP 离线镜像包分发基址（由私有镜像站注入，例如 http://<IP>:<PORT>/yujian）
DEFAULT_HTTP_MIRROR=""
DEFAULT_HTTP_PG_IMAGE="postgres:18-alpine"

# 运行期配置项（可通过命令行参数或环境变量覆盖）
ACTION="auto"
INSTALL_DIR="${YUJIAN_INSTALL_DIR:-}"
DEPLOY_MODE="${YUJIAN_DEPLOY_MODE:-}"
PORT="${YUJIAN_PORT:-}"
DOMAIN="${YUJIAN_DOMAIN:-}"
PUBLIC_BASE_URL="${YUJIAN_PUBLIC_BASE_URL:-}"
REGISTRY="${YUJIAN_REGISTRY:-}"
HTTP_MIRROR="${YUJIAN_HTTP_MIRROR:-$DEFAULT_HTTP_MIRROR}"
YUJIAN_IMAGE="${YUJIAN_IMAGE:-}"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-}"
POSTGRES_DB="${POSTGRES_DB:-yujian}"
POSTGRES_USER="${POSTGRES_USER:-yujian}"
POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-}"
YUJIAN_MASTER_KEY="${YUJIAN_MASTER_KEY:-}"
AMAP_WEB_KEY="${YUJIAN_AMAP_WEB_KEY:-}"
TZ_VALUE="${TZ:-Asia/Shanghai}"
# 默认全自动无交互执行，固定默认端口 7078（传入 --interactive 可切回交互向导）
DEFAULT_PORT="7078"
NON_INTERACTIVE="${YUJIAN_NON_INTERACTIVE:-1}"
DRY_RUN="${YUJIAN_DRY_RUN:-0}"
NO_PULL="${YUJIAN_NO_PULL:-0}"
PURGE_VOLUMES=0

# 探测到的运行命令
COMPOSE_CMD=()
DOCKER_PREFIX=()
TTY_AVAILABLE=0

# 终端着色（非 TTY 自动关闭）
if [[ -t 1 ]]; then
  C_RESET='\033[0m'
  C_BOLD='\033[1m'
  C_CYAN='\033[0;36m'
  C_GREEN='\033[0;32m'
  C_YELLOW='\033[0;33m'
  C_RED='\033[0;31m'
  C_DIM='\033[2m'
else
  C_RESET=''
  C_BOLD=''
  C_CYAN=''
  C_GREEN=''
  C_YELLOW=''
  C_RED=''
  C_DIM=''
fi

log_info()    { printf "%b[信息]%b %s\n" "$C_CYAN" "$C_RESET" "$*"; }
log_ok()      { printf "%b[完成]%b %s\n" "$C_GREEN" "$C_RESET" "$*"; }
log_warn()    { printf "%b[提示]%b %s\n" "$C_YELLOW" "$C_RESET" "$*"; }
log_err()     { printf "%b[错误]%b %s\n" "$C_RED" "$C_RESET" "$*" >&2; }

print_banner() {
  printf "\n%b==============================================================%b\n" "$C_CYAN" "$C_RESET"
  printf "%b  驭见（YUJIAN）一键自托管部署向导  v%s%b\n" "$C_BOLD" "$SCRIPT_VERSION" "$C_RESET"
  printf "%b  Rust 单二进制服务端 + PostgreSQL 16 双容器 · 100%% 个人私有%b\n" "$C_DIM" "$C_RESET"
  printf "%b==============================================================%b\n\n" "$C_CYAN" "$C_RESET"
}

print_usage() {
  cat <<'EOF'
驭见（YUJIAN）一键自托管部署脚本

用法：
  bash install.sh [动作选项] [配置选项]
  curl -fSsL 'https://raw.githubusercontent.com/edisonluc/YUJIAN/main/scripts/install.sh' | bash
  curl -fSsL 'https://raw.githubusercontent.com/edisonluc/YUJIAN/main/scripts/install.sh' | bash -s -- [选项]

动作选项：
  --install                 执行首次部署（默认；若目录已部署则进入维护菜单）
  --upgrade                 安全升级现有实例（保留 .env 密钥，更新编排与镜像）
  --backup                  对现有实例执行 PostgreSQL 逻辑热备份
  --status                  查看容器运行与健康检查状态
  --uninstall               停止并移除容器（默认保留数据卷与 .env）
  --purge-volumes           配合 --uninstall 使用，同时删除 Docker 数据卷（高危）
  -h, --help                显示本帮助信息

配置选项：
  --dir <PATH>              部署目录（默认 /opt/yujian，无写权限时回退 ~/yujian）
  --mode <lan|caddy>        部署模式：lan（NAS/局域网/Tailscale）或 caddy（公网自动 HTTPS）
  --port <PORT>             lan 模式宿主机端口（默认 7078）
  --domain <HOST>           caddy 模式公网域名（如 car.example.com）
  --public-url <URL>        配对二维码优先使用的外部访问地址（可选）
  --registry <http|acr|ghcr> 镜像源：http（HTTP 镜像站直下）/ acr（阿里云）/ ghcr（GitHub）
  --http-mirror <URL>       指定 HTTP 镜像包分发基址（如 http://x.x.x.x:18000/yujian）
  --image <IMAGE>           自定义 yujian-server 镜像地址
  --pg-image <IMAGE>        自定义 PostgreSQL 16 镜像地址（支持国内镜像加速前缀）
  --db-password <PASSWORD>  指定 PostgreSQL 密码（留空则自动生成强随机密码）
  --amap-key <KEY>          可选高德 Web 地图 Key（留空使用免 Key 开源底图）
  --no-pull                 离线/预加载镜像模式（跳过 docker compose pull，直接使用本机已有镜像）
  --interactive             启用交互式向导（脚本默认全自动无交互执行）
  --non-interactive         显式指定无交互模式（默认即开启）
  --dry-run                 演练模式（仅生成配置并校验，不拉取或启动容器）
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --install)          ACTION="install"; shift ;;
      --upgrade)          ACTION="upgrade"; shift ;;
      --backup)           ACTION="backup"; shift ;;
      --status)           ACTION="status"; shift ;;
      --uninstall)        ACTION="uninstall"; shift ;;
      --purge-volumes)    PURGE_VOLUMES=1; shift ;;
      --interactive)      NON_INTERACTIVE=0; shift ;;
      --non-interactive)  NON_INTERACTIVE=1; shift ;;
      --dry-run)          DRY_RUN=1; shift ;;
      --no-pull)          NO_PULL=1; shift ;;
      --dir)              INSTALL_DIR="${2:?--dir 需要指定路径}"; shift 2 ;;
      --mode)             DEPLOY_MODE="${2:?--mode 需要指定 lan 或 caddy}"; shift 2 ;;
      --port)             PORT="${2:?--port 需要指定端口号}"; shift 2 ;;
      --domain)           DOMAIN="${2:?--domain 需要指定域名}"; shift 2 ;;
      --public-url)       PUBLIC_BASE_URL="${2:?--public-url 需要指定完整 URL}"; shift 2 ;;
      --registry)         REGISTRY="${2:?--registry 需要指定 http、acr 或 ghcr}"; shift 2 ;;
      --http-mirror)      HTTP_MIRROR="${2:?--http-mirror 需要指定 URL}"; shift 2 ;;
      --image)            YUJIAN_IMAGE="${2:?--image 需要指定镜像地址}"; shift 2 ;;
      --pg-image)         POSTGRES_IMAGE="${2:?--pg-image 需要指定镜像地址}"; shift 2 ;;
      --db-password)      POSTGRES_PASSWORD="${2:?--db-password 需要指定密码}"; shift 2 ;;
      --amap-key)         AMAP_WEB_KEY="${2:?--amap-key 需要指定高德 Key}"; shift 2 ;;
      -h|--help)          print_usage; exit 0 ;;
      *)
        log_err "未知参数：$1（可执行 --help 查看帮助）"
        exit 1
        ;;
    esac
  done
}

detect_tty() {
  if [[ "$NON_INTERACTIVE" == "1" ]]; then
    TTY_AVAILABLE=0
    return
  fi
  if [[ -r /dev/tty && -w /dev/tty ]]; then
    TTY_AVAILABLE=1
  else
    TTY_AVAILABLE=0
  fi
}

# 安全交互读取（兼容 curl | bash 管道）
prompt_value() {
  local prompt="$1"
  local default_val="${2:-}"
  local answer=""

  if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
    if [[ -n "$default_val" ]]; then
      printf "%b?%b %s %b[%s]%b: " "$C_CYAN" "$C_RESET" "$prompt" "$C_DIM" "$default_val" "$C_RESET" >/dev/tty
    else
      printf "%b?%b %s: " "$C_CYAN" "$C_RESET" "$prompt" >/dev/tty
    fi
    IFS= read -r answer </dev/tty || answer=""
  fi

  if [[ -z "$answer" ]]; then
    printf "%s" "$default_val"
  else
    printf "%s" "$answer"
  fi
}

prompt_secret() {
  local prompt="$1"
  local answer=""

  if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
    printf "%b?%b %s: " "$C_CYAN" "$C_RESET" "$prompt" >/dev/tty
    IFS= read -r -s answer </dev/tty || answer=""
    printf "\n" >/dev/tty
  fi

  printf "%s" "$answer"
}

prompt_confirm() {
  local prompt="$1"
  local default_yn="${2:-N}"
  local hint="[y/N]"
  [[ "$default_yn" == "Y" ]] && hint="[Y/n]"

  if [[ "$TTY_AVAILABLE" -ne 1 ]]; then
    [[ "$default_yn" == "Y" ]]
    return
  fi

  local answer=""
  printf "%b?%b %s %b%s%b: " "$C_CYAN" "$C_RESET" "$prompt" "$C_DIM" "$hint" "$C_RESET" >/dev/tty
  IFS= read -r answer </dev/tty || answer=""
  answer="${answer:-$default_yn}"
  [[ "$answer" =~ ^[Yy]$ ]]
}

# 安全随机数生成（优先 openssl，回退 python3 / /dev/urandom）
generate_hex_secret() {
  local bytes="${1:-24}"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import secrets; print(secrets.token_hex($bytes))"
  else
    LC_ALL=C tr -dc 'a-f0-9' </dev/urandom | head -c "$((bytes * 2))"
  fi
}

generate_base64_key() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -base64 32 | tr -d '\r\n'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import base64, os; print(base64.b64encode(os.urandom(32)).decode())'
  else
    head -c 32 /dev/urandom | base64 | tr -d '\r\n'
  fi
}

is_port_in_use() {
  local check_port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -tlnH 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${check_port}$"
  elif command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"$check_port" -sTCP:LISTEN -n -P >/dev/null 2>&1
  elif command -v netstat >/dev/null 2>&1; then
    netstat -tln 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${check_port}$"
  else
    return 1
  fi
}

detect_default_install_dir() {
  if [[ -n "$INSTALL_DIR" ]]; then
    return
  fi
  if [[ "$(id -u)" -eq 0 ]] || [[ -w "/opt" ]]; then
    INSTALL_DIR="/opt/yujian"
  else
    INSTALL_DIR="${HOME}/yujian"
  fi
}

detect_docker() {
  if [[ "$DRY_RUN" == "1" ]]; then
    if command -v docker >/dev/null 2>&1; then
      DOCKER_PREFIX=(docker)
      if docker compose version >/dev/null 2>&1; then
        COMPOSE_CMD=(docker compose)
      elif command -v docker-compose >/dev/null 2>&1; then
        COMPOSE_CMD=(docker-compose)
      fi
    fi
    return
  fi

  if ! command -v docker >/dev/null 2>&1; then
    log_warn "未检测到 Docker，驭见服务端需要 Docker 与 Docker Compose 运行环境。"
    if [[ "$(uname -s)" == "Linux" ]] && prompt_confirm "是否尝试使用官方脚本自动安装 Docker（Linux）？" "N"; then
      if [[ "$(id -u)" -eq 0 ]]; then
        curl -fSsL https://get.docker.com | sh
      elif command -v sudo >/dev/null 2>&1; then
        curl -fSsL https://get.docker.com | sudo sh
      else
        log_err "当前既非 root 且无 sudo，无法自动安装 Docker。请先手动安装 Docker 后重试。"
        exit 1
      fi
      if command -v systemctl >/dev/null 2>&1; then
        systemctl enable --now docker >/dev/null 2>&1 || sudo systemctl enable --now docker >/dev/null 2>&1 || true
      fi
    else
      log_err "请先安装 Docker（NAS 用户请在应用商店启用 Docker / Container Manager），再重新运行本脚本。"
      exit 1
    fi
  fi

  # 检测是否需要 sudo 调用 Docker
  if docker info >/dev/null 2>&1; then
    DOCKER_PREFIX=(docker)
  elif command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
    DOCKER_PREFIX=(sudo docker)
    log_info "已自动通过 sudo 访问 Docker 守护进程。"
  else
    log_err "Docker 已安装，但守护进程未运行或当前用户无权访问（可尝试：sudo bash 或将当前用户加入 docker 用户组）。"
    exit 1
  fi

  if "${DOCKER_PREFIX[@]}" compose version >/dev/null 2>&1; then
    COMPOSE_CMD=("${DOCKER_PREFIX[@]}" compose)
  elif command -v docker-compose >/dev/null 2>&1; then
    if [[ "${DOCKER_PREFIX[0]}" == "sudo" ]]; then
      COMPOSE_CMD=(sudo docker-compose)
    else
      COMPOSE_CMD=(docker-compose)
    fi
  else
    log_err "未检测到 Docker Compose（docker compose / docker-compose），请安装 Compose 插件后重试。"
    exit 1
  fi
}

# 读取已有 .env 中的单项值（仅读不执行，防止恶意注入）
read_env_value() {
  local env_file="$1"
  local key="$2"
  if [[ ! -f "$env_file" ]]; then
    return
  fi
  awk -F'=' -v k="$key" '
    $0 !~ /^[[:space:]]*#/ && $1 == k {
      sub(/^[^=]*=/, "", $0)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
      gsub(/^["'\'']|["'\'']$/, "", $0)
      print $0
      exit
    }
  ' "$env_file"
}

compose_files_for_dir() {
  local dir="$1"
  local args=(-f "$dir/docker-compose.yml")
  if [[ -f "$dir/docker-compose.caddy.yml" ]]; then
    args+=(-f "$dir/docker-compose.caddy.yml")
  fi
  printf "%s\n" "${args[@]}"
}

write_compose_files() {
  local dir="$1"
  local mode="$2"

  mkdir -p "$dir"

  cat >"$dir/docker-compose.yml" <<'EOF'
services:
  postgres:
    image: ${POSTGRES_IMAGE:-postgres:16-alpine}
    container_name: yujian-postgres
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${POSTGRES_DB:-yujian}
      POSTGRES_USER: ${POSTGRES_USER:-yujian}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?请先在 .env 中设置强随机 POSTGRES_PASSWORD}
      PGDATA: /var/lib/postgresql/data
      TZ: ${TZ:-Asia/Shanghai}
    volumes:
      - yujian_pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${POSTGRES_USER:-yujian} -d ${POSTGRES_DB:-yujian}"]
      interval: 10s
      timeout: 5s
      retries: 5
    networks:
      - yujian_internal

  yujian:
    # 默认 GHCR 镜像；国内网络可切换为阿里云 ACR 镜像地址（见 .env）
    image: ${YUJIAN_IMAGE:-ghcr.io/edisonluc/yujian-server:latest}
    container_name: yujian-server
    restart: unless-stopped
    depends_on:
      postgres:
        condition: service_healthy
    ports:
      - "${YUJIAN_PORT:-7078}:8080"
    environment:
      YUJIAN_BIND: "0.0.0.0:8080"
      DATABASE_URL: "postgres://${POSTGRES_USER:-yujian}:${POSTGRES_PASSWORD}@postgres:5432/${POSTGRES_DB:-yujian}"
      YUJIAN_MASTER_KEY: ${YUJIAN_MASTER_KEY:?请先在 .env 中设置 32 字节 Base64 主密钥 YUJIAN_MASTER_KEY}
      YUJIAN_SECURE_COOKIE: ${YUJIAN_SECURE_COOKIE:-false}
      YUJIAN_APP_ATTEST_MODE: ${YUJIAN_APP_ATTEST_MODE:-enforce}
      YUJIAN_APP_ID: ${YUJIAN_APP_ID:-JCLGGFTLPJ.com.luchong.yujian}
      YUJIAN_AMAP_WEB_KEY: ${YUJIAN_AMAP_WEB_KEY:-}
      YUJIAN_PUBLIC_BASE_URL: ${YUJIAN_PUBLIC_BASE_URL:-}
      YUJIAN_DATA_DIR: "/data"
      TZ: ${TZ:-Asia/Shanghai}
      RUST_LOG: ${RUST_LOG:-info,yujian_server=info}
    volumes:
      - yujian_data:/data
    healthcheck:
      test: ["CMD", "/yujian-server", "healthcheck"]
      interval: 15s
      timeout: 5s
      retries: 3
    networks:
      - yujian_internal

volumes:
  yujian_pgdata:
  yujian_data:

networks:
  yujian_internal:
    driver: bridge
EOF

  if [[ "$mode" == "caddy" ]]; then
    cat >"$dir/docker-compose.caddy.yml" <<'EOF'
# 公网轻量云自动 HTTPS 扩展编排
# 启动命令：docker compose -f docker-compose.yml -f docker-compose.caddy.yml up -d
services:
  yujian:
    # 公网模式关闭宿主机明文端口直曝，仅由 Caddy 反代
    ports: !reset []
    environment:
      YUJIAN_SECURE_COOKIE: "true"

  caddy:
    image: ${CADDY_IMAGE:-caddy:2-alpine}
    container_name: yujian-caddy
    restart: unless-stopped
    depends_on:
      yujian:
        condition: service_healthy
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    environment:
      YUJIAN_DOMAIN: ${YUJIAN_DOMAIN:?请先在 .env 中填写已解析到本机的域名 YUJIAN_DOMAIN}
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    networks:
      - yujian_internal

volumes:
  caddy_data:
  caddy_config:
EOF

    cat >"$dir/Caddyfile" <<'EOF'
{$YUJIAN_DOMAIN} {
    encode zstd gzip

    header {
        Strict-Transport-Security "max-age=31536000; includeSubDomains"
        X-Content-Type-Options "nosniff"
        X-Frame-Options "DENY"
        Referrer-Policy "strict-origin-when-cross-origin"
        -Server
    }

    reverse_proxy yujian:8080
}
EOF
  fi
}

write_env_file() {
  local dir="$1"
  local mode="$2"
  local secure_cookie="false"
  [[ "$mode" == "caddy" ]] && secure_cookie="true"

  local env_file="$dir/.env"
  umask 077
  cat >"$env_file" <<EOF
# ============================================================
# 驭见（YUJIAN）自托管环境配置（由 install.sh 自动生成）
# 警告：请单独离线备份 YUJIAN_MASTER_KEY，丢失将无法解密已存凭据！
# ============================================================

# 服务端与数据库镜像
YUJIAN_IMAGE=${YUJIAN_IMAGE}
POSTGRES_IMAGE=${POSTGRES_IMAGE}
YUJIAN_HTTP_MIRROR=${HTTP_MIRROR}

# 部署模式（lan 或 caddy）与端口
YUJIAN_DEPLOY_MODE=${mode}
YUJIAN_PORT=${PORT}

# PostgreSQL 16 配置
POSTGRES_DB=${POSTGRES_DB}
POSTGRES_USER=${POSTGRES_USER}
POSTGRES_PASSWORD=${POSTGRES_PASSWORD}

# 32 字节 Base64 凭据加密主密钥
YUJIAN_MASTER_KEY=${YUJIAN_MASTER_KEY}

# 时区与安全 Cookie
TZ=${TZ_VALUE}
YUJIAN_SECURE_COOKIE=${secure_cookie}

# 公网域名与外部访问基址（按需填写）
YUJIAN_DOMAIN=${DOMAIN}
YUJIAN_PUBLIC_BASE_URL=${PUBLIC_BASE_URL}

# 可选高德 Web 地图 Key（留空自动使用免 Key 开源底图）
YUJIAN_AMAP_WEB_KEY=${AMAP_WEB_KEY}

# 日志级别
RUST_LOG=info,yujian_server=info
EOF
  chmod 600 "$env_file"
}

detect_lan_ip() {
  local ip=""
  if command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  if [[ -z "$ip" ]] && command -v ipconfig >/dev/null 2>&1; then
    ip="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)"
  fi
  printf "%s" "${ip:-127.0.0.1}"
}

detect_public_ip() {
  if ! command -v curl >/dev/null 2>&1; then
    return
  fi
  local ip=""
  # 优先阿里云 ECS 元数据（毫秒级、零外网依赖），其次轻量公网 IP 探测（最多 2 秒）
  ip="$(curl -fsS -m 1 http://100.100.100.200/latest/meta-data/eipv4 2>/dev/null || true)"
  if [[ ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    ip="$(curl -fsS -m 2 https://api.ipify.org 2>/dev/null || curl -fsS -m 2 http://ifconfig.me/ip 2>/dev/null || true)"
  fi
  if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf "%s" "$ip"
  fi
}

detect_tailscale_ip() {
  if command -v tailscale >/dev/null 2>&1; then
    tailscale ip -4 2>/dev/null | head -n 1 || true
  fi
}

wait_for_health() {
  local mode="$1"
  local port="$2"
  local max_wait=60
  local elapsed=0

  log_info "等待 PostgreSQL 16 与 yujian-server 就绪（最多 ${max_wait} 秒）..."
  while [[ $elapsed -lt $max_wait ]]; do
    local status=""
    status="$("${DOCKER_PREFIX[@]}" inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' yujian-server 2>/dev/null || true)"
    if [[ "$status" == "healthy" ]]; then
      log_ok "yujian-server 健康检查通过！"
      return 0
    fi
    if [[ "$mode" == "lan" ]] && command -v curl >/dev/null 2>&1; then
      if curl -fsS -m 2 "http://127.0.0.1:${port}/health/ready" >/dev/null 2>&1 \
        || curl -fsS -m 2 "http://127.0.0.1:${port}/health/live" >/dev/null 2>&1; then
        log_ok "yujian-server HTTP 健康检查通过！"
        return 0
      fi
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done

  log_warn "等待健康检查超时，容器可能仍在初始化中。可执行：cd \"$INSTALL_DIR\" && ${COMPOSE_CMD[*]} logs -f"
  return 0
}

run_compose() {
  local dir="$1"
  shift
  local file_args=(-f "$dir/docker-compose.yml")
  if [[ -f "$dir/docker-compose.caddy.yml" ]]; then
    file_args+=(-f "$dir/docker-compose.caddy.yml")
  fi

  if [[ "$DRY_RUN" == "1" ]]; then
    log_info "[dry-run] 跳过执行：docker compose ${file_args[*]} $*"
    return 0
  fi

  (cd "$dir" && "${COMPOSE_CMD[@]}" "${file_args[@]}" "$@")
}

download_and_load_image_tar() {
  local tar_url="$1"
  local label="$2"
  log_info "从 HTTP 分发站下载并导入 ${label}：${tar_url}"
  if ! command -v curl >/dev/null 2>&1; then
    log_err "缺少 curl，无法从 HTTP 分发站下载镜像包。"
    exit 1
  fi
  if command -v gzip >/dev/null 2>&1; then
    curl -fSL "$tar_url" | gzip -dc | "${DOCKER_PREFIX[@]}" load
  else
    curl -fSL "$tar_url" | "${DOCKER_PREFIX[@]}" load
  fi
  log_ok "${label} 导入完成。"
}

pull_or_use_local_images() {
  local dir="$1"
  local force_refresh="${2:-0}"
  local app_img pg_img mirror_url
  app_img="$(read_env_value "$dir/.env" "YUJIAN_IMAGE")"
  pg_img="$(read_env_value "$dir/.env" "POSTGRES_IMAGE")"
  mirror_url="$(read_env_value "$dir/.env" "YUJIAN_HTTP_MIRROR")"
  mirror_url="${mirror_url:-$HTTP_MIRROR}"
  app_img="${app_img:-$DEFAULT_GHCR_IMAGE}"
  pg_img="${pg_img:-$DEFAULT_PG_IMAGE}"

  if [[ "$NO_PULL" == "1" ]]; then
    log_info "离线/本地镜像模式（--no-pull）：跳过远程拉取，直接使用本机镜像。"
    return 0
  fi

  # 若配置了 HTTP 镜像包分发站，则通过 HTTP 直接下载 .tar.gz 并 docker load，无需访问 GitHub / Docker Hub
  if [[ -n "$mirror_url" && ( "$app_img" == "yujian-server:local" || "${REGISTRY:-}" == "http" ) ]]; then
    mirror_url="${mirror_url%/}"
    if [[ "$DRY_RUN" == "1" ]]; then
      log_info "[dry-run] 跳过 HTTP 镜像包下载：${mirror_url}/images/yujian-server-amd64.tar.gz"
      return 0
    fi
    if [[ "$force_refresh" == "1" ]] || ! "${DOCKER_PREFIX[@]}" image inspect "$app_img" >/dev/null 2>&1; then
      download_and_load_image_tar "${mirror_url}/images/yujian-server-amd64.tar.gz" "yujian-server 镜像"
    else
      log_info "本机已存在 ${app_img}，跳过重复下载（执行 --upgrade 可强制更新）。"
    fi
    if ! "${DOCKER_PREFIX[@]}" image inspect "$pg_img" >/dev/null 2>&1; then
      download_and_load_image_tar "${mirror_url}/images/postgres-alpine-amd64.tar.gz" "PostgreSQL 镜像（${pg_img}）"
    else
      log_info "本机已存在数据库镜像 ${pg_img}，跳过重复下载。"
    fi
    return 0
  fi

  if [[ "$DRY_RUN" == "1" ]]; then
    run_compose "$dir" pull
    return 0
  fi

  if ! run_compose "$dir" pull; then
    if "${DOCKER_PREFIX[@]}" image inspect "$app_img" >/dev/null 2>&1 \
      && "${DOCKER_PREFIX[@]}" image inspect "$pg_img" >/dev/null 2>&1; then
      log_warn "远程镜像拉取失败，检测到本机已预加载所需镜像（${app_img} / ${pg_img}），自动切换本地启动。"
      return 0
    fi
    if [[ -n "$mirror_url" ]]; then
      mirror_url="${mirror_url%/}"
      log_warn "常规镜像仓库拉取失败，自动回退至 HTTP 分发站：${mirror_url}"
      download_and_load_image_tar "${mirror_url}/images/yujian-server-amd64.tar.gz" "yujian-server 镜像"
      if ! "${DOCKER_PREFIX[@]}" image inspect "$pg_img" >/dev/null 2>&1; then
        download_and_load_image_tar "${mirror_url}/images/postgres-alpine-amd64.tar.gz" "PostgreSQL 镜像"
      fi
      return 0
    fi
    log_err "拉取镜像失败，且本机未缓存完整镜像。请检查网络、切换国内 ACR 镜像源，或预加载离线镜像后追加 --no-pull。"
    exit 1
  fi
}

print_install_summary() {
  local dir="$1"
  local mode="$2"
  local port="$3"
  local domain="$4"
  local lan_ip pub_ip ts_ip access_url

  lan_ip="$(detect_lan_ip)"
  pub_ip=""
  [[ "$DRY_RUN" != "1" ]] && pub_ip="$(detect_public_ip)"
  ts_ip="$(detect_tailscale_ip)"

  if [[ "$mode" == "caddy" && -n "$domain" ]]; then
    access_url="https://${domain}"
  elif [[ -n "$pub_ip" && "$pub_ip" != "$lan_ip" ]]; then
    access_url="http://${pub_ip}:${port}"
  else
    access_url="http://${lan_ip}:${port}"
  fi

  printf "\n%b==============================================================%b\n" "$C_GREEN" "$C_RESET"
  printf "%b  驭见（YUJIAN）部署完成！%b\n" "$C_BOLD" "$C_RESET"
  printf "%b==============================================================%b\n" "$C_GREEN" "$C_RESET"
  printf "  部署目录：  %s\n" "$dir"
  printf "  访问地址：  %b%s%b\n" "$C_CYAN" "$access_url" "$C_RESET"
  if [[ "$mode" == "lan" ]]; then
    if [[ -n "$pub_ip" && "$pub_ip" != "$lan_ip" ]]; then
      printf "  内网访问：  http://%s:%s\n" "$lan_ip" "$port"
    fi
    printf "  本机访问：  http://localhost:%s\n" "$port"
    if [[ -n "$ts_ip" ]]; then
      printf "  Tailscale： http://%s:%s\n" "$ts_ip" "$port"
    fi
  fi
  printf "\n%b首次使用 3 步引导：%b\n" "$C_BOLD" "$C_RESET"
  printf "  1. 浏览器打开上述地址，通过两步向导设置您的私有实例密码（无弱默认密码）。\n"
  printf "  2. 在「设置 → 数据源绑定」中自主完成只读上游授权。\n"
  printf "  3. 在「设置 → iOS 客户端配对中心」生成配对二维码，用 iPhone「驭见」App 扫码连接。\n"
  printf "\n%b重要安全提示：%b\n" "$C_YELLOW" "$C_RESET"
  printf "  请务必将 %s/.env 中的 YUJIAN_MASTER_KEY 单独离线备份！\n" "$dir"
  printf "  若主密钥丢失，即使有数据库备份也无法解密已存储的上游凭据。\n"
  printf "\n%b常用维护命令：%b\n" "$C_BOLD" "$C_RESET"
  printf "  升级镜像：  bash %s/install.sh --upgrade --dir %s\n" "$dir" "$dir"
  printf "  热备份库：  bash %s/install.sh --backup --dir %s\n" "$dir" "$dir"
  printf "  查看状态：  bash %s/install.sh --status --dir %s\n" "$dir" "$dir"
  printf "  查看日志：  cd %s && docker compose logs -f yujian\n" "$dir"
  printf "%b==============================================================%b\n\n" "$C_GREEN" "$C_RESET"
}

save_local_copy() {
  local dir="$1"
  # 若本地是通过文件执行则复制一份到部署目录便于后续维护；管道执行且配置了 HTTP 分发站时顺带拉取一份留存
  if [[ -f "${BASH_SOURCE[0]:-}" && "${BASH_SOURCE[0]}" != "/dev/fd/"* ]]; then
    local src_abs dst_abs
    src_abs="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
    dst_abs="$dir/install.sh"
    if [[ "$src_abs" != "$dst_abs" ]]; then
      cp "$src_abs" "$dst_abs"
      chmod +x "$dst_abs"
    fi
  elif [[ -n "$HTTP_MIRROR" && "$DRY_RUN" != "1" ]] && command -v curl >/dev/null 2>&1; then
    curl -fsSL -m 10 "${HTTP_MIRROR%/}/scripts/install.sh" -o "$dir/install.sh" 2>/dev/null && chmod +x "$dir/install.sh" || true
  fi
}

do_install() {
  if [[ -f "$INSTALL_DIR/.env" && -f "$INSTALL_DIR/docker-compose.yml" ]]; then
    log_warn "检测到 $INSTALL_DIR 已存在部署配置，自动转为安全升级（保留现有 .env 密钥）。"
    do_upgrade
    return
  fi

  # 1. 部署目录确认
  if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
    INSTALL_DIR="$(prompt_value "部署目录" "$INSTALL_DIR")"
  fi

  # 2. 镜像源选择
  if [[ -z "$YUJIAN_IMAGE" ]]; then
    if [[ -z "$REGISTRY" && "$TTY_AVAILABLE" -eq 1 ]]; then
      printf "\n%b选择容器镜像源：%b\n" "$C_BOLD" "$C_RESET" >/dev/tty
      if [[ -n "$HTTP_MIRROR" ]]; then
        printf "  1) 自建 HTTP 镜像分发站（%s，免 GitHub/Docker Hub，推荐）\n" "$HTTP_MIRROR" >/dev/tty
        printf "  2) 阿里云 ACR（国内网络推荐）\n" >/dev/tty
        printf "  3) GitHub GHCR（海外网络）\n" >/dev/tty
        printf "  4) 自定义镜像地址\n" >/dev/tty
        local reg_choice
        reg_choice="$(prompt_value "请输入序号" "1")"
        case "$reg_choice" in
          1) REGISTRY="http" ;;
          2) REGISTRY="acr" ;;
          3) REGISTRY="ghcr" ;;
          4) YUJIAN_IMAGE="$(prompt_value "请输入完整 yujian-server 镜像地址" "$DEFAULT_ACR_IMAGE")" ;;
          *) REGISTRY="http" ;;
        esac
      else
        printf "  1) 阿里云 ACR（国内网络推荐，免代理高速拉取）\n" >/dev/tty
        printf "  2) GitHub GHCR（海外网络 / 官方默认）\n" >/dev/tty
        printf "  3) 自定义镜像地址\n" >/dev/tty
        local reg_choice
        reg_choice="$(prompt_value "请输入序号" "1")"
        case "$reg_choice" in
          1) REGISTRY="acr" ;;
          2) REGISTRY="ghcr" ;;
          3) YUJIAN_IMAGE="$(prompt_value "请输入完整 yujian-server 镜像地址" "$DEFAULT_ACR_IMAGE")" ;;
          *) REGISTRY="acr" ;;
        esac
      fi
    fi

    if [[ -z "$YUJIAN_IMAGE" ]]; then
      local default_reg="acr"
      [[ -n "$HTTP_MIRROR" ]] && default_reg="http"
      case "${REGISTRY:-$default_reg}" in
        http) YUJIAN_IMAGE="yujian-server:local" ;;
        ghcr) YUJIAN_IMAGE="$DEFAULT_GHCR_IMAGE" ;;
        acr|*) YUJIAN_IMAGE="$DEFAULT_ACR_IMAGE" ;;
      esac
    fi
  fi

  if [[ -z "$POSTGRES_IMAGE" ]]; then
    local pg_default="$DEFAULT_PG_IMAGE"
    if [[ -n "$HTTP_MIRROR" && ( "${REGISTRY:-}" == "http" || "$YUJIAN_IMAGE" == "yujian-server:local" ) ]]; then
      pg_default="$DEFAULT_HTTP_PG_IMAGE"
    fi
    if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
      POSTGRES_IMAGE="$(prompt_value "PostgreSQL 镜像（默认直接回车）" "$pg_default")"
    else
      POSTGRES_IMAGE="$pg_default"
    fi
  fi

  # 3. 部署模式
  if [[ -z "$DEPLOY_MODE" ]]; then
    if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
      printf "\n%b选择网络部署模式：%b\n" "$C_BOLD" "$C_RESET" >/dev/tty
      printf "  1) 家用 NAS / 局域网 / Tailscale 模式（推荐，¥0 成本，开放单个 HTTP 端口）\n" >/dev/tty
      printf "  2) 公网云服务器 + Caddy 自动 HTTPS 模式（需要已解析的公网域名并放行 80/443）\n" >/dev/tty
      local mode_choice
      mode_choice="$(prompt_value "请输入序号" "1")"
      case "$mode_choice" in
        2) DEPLOY_MODE="caddy" ;;
        *) DEPLOY_MODE="lan" ;;
      esac
    else
      DEPLOY_MODE="lan"
    fi
  fi

  if [[ "$DEPLOY_MODE" != "lan" && "$DEPLOY_MODE" != "caddy" ]]; then
    log_err "不支持的部署模式：$DEPLOY_MODE（仅支持 lan 或 caddy）"
    exit 1
  fi

  # 4. 端口 / 域名配置
  if [[ "$DEPLOY_MODE" == "lan" ]]; then
    PORT="${PORT:-$DEFAULT_PORT}"
    if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
      while true; do
        PORT="$(prompt_value "Web 访问端口" "$PORT")"
        if [[ ! "$PORT" =~ ^[0-9]+$ ]] || [[ "$PORT" -lt 1 || "$PORT" -gt 65535 ]]; then
          log_warn "请输入 1-65535 之间的有效端口号。"
          PORT="$DEFAULT_PORT"
          continue
        fi
        if [[ "$DRY_RUN" != "1" ]] && is_port_in_use "$PORT"; then
          log_warn "检测到宿主机端口 $PORT 已被占用，建议更换端口。"
          if ! prompt_confirm "仍要使用端口 $PORT 吗？" "N"; then
            PORT="7079"
            continue
          fi
        fi
        break
      done
      if [[ -z "$PUBLIC_BASE_URL" ]]; then
        PUBLIC_BASE_URL="$(prompt_value "外部访问基址（如 Tailscale 地址 http://100.x.y.z:${PORT}，可留空）" "")"
      fi
    fi
  else
    PORT="${PORT:-$DEFAULT_PORT}"
    if [[ -z "$DOMAIN" && "$TTY_AVAILABLE" -eq 1 ]]; then
      while [[ -z "$DOMAIN" ]]; do
        DOMAIN="$(prompt_value "已解析到本机的公网域名（例如 car.example.com）" "")"
        DOMAIN="${DOMAIN#https://}"
        DOMAIN="${DOMAIN#http://}"
        DOMAIN="${DOMAIN%%/*}"
        if [[ -z "$DOMAIN" ]]; then
          log_warn "Caddy 自动 HTTPS 模式必须提供有效域名。"
        fi
      done
    fi
    if [[ -z "$DOMAIN" ]]; then
      log_err "caddy 模式必须通过 --domain 或 YUJIAN_DOMAIN 指定域名。"
      exit 1
    fi
    PUBLIC_BASE_URL="${PUBLIC_BASE_URL:-https://${DOMAIN}}"
    if [[ "$DRY_RUN" != "1" ]]; then
      for p in 80 443; do
        if is_port_in_use "$p"; then
          log_warn "检测到端口 $p 已被占用，Caddy 自动申请证书需要独占 80/443 端口。"
        fi
      done
    fi
  fi

  # 5. 数据库密码与主密钥
  if [[ -z "$POSTGRES_PASSWORD" ]]; then
    if [[ "$TTY_AVAILABLE" -eq 1 ]]; then
      local input_pwd
      input_pwd="$(prompt_secret "PostgreSQL 数据库密码（直接回车自动生成 48 位强随机密码）")"
      if [[ -n "$input_pwd" ]]; then
        POSTGRES_PASSWORD="$input_pwd"
      else
        POSTGRES_PASSWORD="$(generate_hex_secret 24)"
        log_info "已自动生成强随机数据库密码。"
      fi
    else
      POSTGRES_PASSWORD="$(generate_hex_secret 24)"
    fi
  fi

  if [[ -z "$YUJIAN_MASTER_KEY" ]]; then
    YUJIAN_MASTER_KEY="$(generate_base64_key)"
    log_info "已自动生成 32 字节 Base64 凭据加密主密钥（YUJIAN_MASTER_KEY）。"
  fi

  # 6. 可选高德 Web Key
  if [[ -z "$AMAP_WEB_KEY" && "$TTY_AVAILABLE" -eq 1 ]]; then
    AMAP_WEB_KEY="$(prompt_value "可选高德 Web 地图 Key（留空自动使用免 Key 开源底图）" "")"
  fi

  # 7. 写入配置与编排
  log_info "正在生成部署配置：$INSTALL_DIR"
  write_compose_files "$INSTALL_DIR" "$DEPLOY_MODE"
  write_env_file "$INSTALL_DIR" "$DEPLOY_MODE"
  save_local_copy "$INSTALL_DIR"

  # 若本机有 docker compose，顺带做一次静态 YAML 校验
  if [[ "${#COMPOSE_CMD[@]}" -gt 0 ]]; then
    local cfg_args=(-f "$INSTALL_DIR/docker-compose.yml")
    [[ -f "$INSTALL_DIR/docker-compose.caddy.yml" ]] && cfg_args+=(-f "$INSTALL_DIR/docker-compose.caddy.yml")
    if (cd "$INSTALL_DIR" && "${COMPOSE_CMD[@]}" "${cfg_args[@]}" config -q >/dev/null 2>&1); then
      log_ok "Docker Compose 编排校验通过。"
    fi
  fi

  # 8. 拉取镜像并启动
  log_info "准备容器镜像并启动服务..."
  pull_or_use_local_images "$INSTALL_DIR"
  run_compose "$INSTALL_DIR" up -d

  if [[ "$DRY_RUN" != "1" ]]; then
    wait_for_health "$DEPLOY_MODE" "$PORT"
  fi

  print_install_summary "$INSTALL_DIR" "$DEPLOY_MODE" "$PORT" "$DOMAIN"
}

do_upgrade() {
  if [[ ! -f "$INSTALL_DIR/.env" ]]; then
    log_err "未在 $INSTALL_DIR 找到 .env，无法执行升级。请确认 --dir 路径或先执行全新安装。"
    exit 1
  fi

  local mode
  mode="$(read_env_value "$INSTALL_DIR/.env" "YUJIAN_DEPLOY_MODE")"
  if [[ -z "$mode" ]]; then
    if [[ -f "$INSTALL_DIR/docker-compose.caddy.yml" ]]; then
      mode="caddy"
    else
      mode="lan"
    fi
  fi

  log_info "安全升级模式：严格保留现有 $INSTALL_DIR/.env（主密钥与数据库密码不改动）。"
  write_compose_files "$INSTALL_DIR" "$mode"
  save_local_copy "$INSTALL_DIR"

  pull_or_use_local_images "$INSTALL_DIR" 1
  run_compose "$INSTALL_DIR" up -d --remove-orphans

  if [[ "$DRY_RUN" != "1" ]]; then
    local port
    port="$(read_env_value "$INSTALL_DIR/.env" "YUJIAN_PORT")"
    wait_for_health "$mode" "${port:-$DEFAULT_PORT}"
  fi
  log_ok "升级完成！"
}

do_backup() {
  if [[ ! -f "$INSTALL_DIR/.env" ]]; then
    log_err "未在 $INSTALL_DIR 找到 .env，请通过 --dir 指定部署目录。"
    exit 1
  fi

  local db_user db_name backup_dir backup_file
  db_user="$(read_env_value "$INSTALL_DIR/.env" "POSTGRES_USER")"
  db_name="$(read_env_value "$INSTALL_DIR/.env" "POSTGRES_DB")"
  db_user="${db_user:-yujian}"
  db_name="${db_name:-yujian}"

  backup_dir="$INSTALL_DIR/backups"
  mkdir -p "$backup_dir"
  backup_file="$backup_dir/yujian-backup-$(date +%Y%m%d-%H%M%S).dump"

  if [[ "$DRY_RUN" == "1" ]]; then
    log_info "[dry-run] 跳过执行：docker exec yujian-postgres pg_dump -U $db_user -Fc $db_name > $backup_file"
    return 0
  fi

  log_info "正在热备份 PostgreSQL 16 数据库至 $backup_file ..."
  "${DOCKER_PREFIX[@]}" exec yujian-postgres pg_dump -U "$db_user" -Fc "$db_name" >"$backup_file"
  chmod 600 "$backup_file"
  log_ok "数据库备份完成：$backup_file"
  log_warn "请将此备份文件与 $INSTALL_DIR/.env 中的 YUJIAN_MASTER_KEY 分开异地保存。"
}

do_status() {
  if [[ ! -f "$INSTALL_DIR/docker-compose.yml" ]]; then
    log_err "未在 $INSTALL_DIR 找到 docker-compose.yml。"
    exit 1
  fi
  run_compose "$INSTALL_DIR" ps
}

do_uninstall() {
  if [[ ! -f "$INSTALL_DIR/docker-compose.yml" ]]; then
    log_err "未在 $INSTALL_DIR 找到 docker-compose.yml。"
    exit 1
  fi

  if [[ "$PURGE_VOLUMES" -eq 1 ]]; then
    log_warn "即将停止容器并【永久删除】PostgreSQL 数据卷与上传数据卷！"
    if [[ "$TTY_AVAILABLE" -eq 1 ]] && ! prompt_confirm "确认彻底删除所有数据库与数据卷？此操作不可恢复" "N"; then
      log_info "已取消卸载。"
      exit 0
    fi
    run_compose "$INSTALL_DIR" down -v
  else
    log_info "即将停止并移除容器（保留数据库数据卷与 $INSTALL_DIR/.env 配置）。"
    run_compose "$INSTALL_DIR" down
  fi
  log_ok "卸载操作完成。"
}

interactive_existing_menu() {
  printf "%b检测到已有部署目录：%s%b\n\n" "$C_YELLOW" "$INSTALL_DIR" "$C_RESET" >/dev/tty
  printf "  1) 安全升级镜像与编排（保留现有密钥与数据，推荐）\n" >/dev/tty
  printf "  2) 立即热备份 PostgreSQL 数据库\n" >/dev/tty
  printf "  3) 查看容器运行状态\n" >/dev/tty
  printf "  4) 停止并卸载容器（保留数据卷）\n" >/dev/tty
  printf "  0) 退出\n" >/dev/tty
  local choice
  choice="$(prompt_value "请选择操作" "1")"
  case "$choice" in
    1) do_upgrade ;;
    2) do_backup ;;
    3) do_status ;;
    4) do_uninstall ;;
    0) log_info "已退出。" ;;
    *) log_err "无效选项：$choice"; exit 1 ;;
  esac
}

main() {
  parse_args "$@"
  detect_tty
  detect_default_install_dir
  print_banner
  detect_docker

  case "$ACTION" in
    install)   do_install ;;
    upgrade)   do_upgrade ;;
    backup)    do_backup ;;
    status)    do_status ;;
    uninstall) do_uninstall ;;
    auto)
      if [[ -f "$INSTALL_DIR/.env" && -f "$INSTALL_DIR/docker-compose.yml" && "$TTY_AVAILABLE" -eq 1 ]]; then
        interactive_existing_menu
      else
        do_install
      fi
      ;;
  esac
}

main "$@"
