#!/usr/bin/env bash
#
# Go (Golang) Linux 一键安装脚本
# 功能：自动获取最新稳定版、自定义目录、自动配置环境变量、多架构支持
#
set -euo pipefail

# ==================== 配置 ====================
INSTALL_DIR="/usr/local/go"      # 默认系统级安装目录
USER_MODE=false                  # 默认系统级（false），true 则仅当前用户
TARGET_VERSION=""                # 空则自动获取最新版
ARCH=""                          # 空则自动检测
SHELL_RC=""                      # 自动检测 shell 配置文件

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

# ==================== 参数解析 ====================
usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

OPTIONS:
    -d, --dir DIR       指定安装目录 (默认: /usr/local/go)
    -u, --user          用户级安装模式 (目录默认: ~/.local/go, 无需 sudo)
    -v, --version VER   安装指定版本 (默认自动获取最新稳定版)
    -a, --arch ARCH     指定架构 (amd64/arm64/armv6l/386; 默认自动检测)
    -h, --help          显示帮助

示例:
    sudo $0                          # 默认系统级安装
    sudo $0 -d /opt/go               # 自定义系统目录
    $0 -u                            # 用户级安装到 ~/.local/go
    $0 -u -d ~/sdk/go1.24            # 用户级安装到自定义目录
    $0 -v 1.22.0 -d /usr/local/go122 # 安装指定版本
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--dir)       INSTALL_DIR="$2"; shift 2 ;;
        -u|--user)      USER_MODE=true; shift ;;
        -v|--version)   TARGET_VERSION="$2"; shift 2 ;;
        -a|--arch)      ARCH="$2"; shift 2 ;;
        -h|--help)      usage ;;
        *)              err "未知参数: $1"; usage ;;
    esac
done

# ==================== 权限与目录处理 ====================
if [[ "$USER_MODE" == true ]]; then
    INSTALL_DIR="${INSTALL_DIR:-$HOME/.local/go}"
    if [[ "$EUID" -eq 0 ]]; then
        warn "你使用了 --user 参数，但以 root 运行。建议普通用户执行。"
    fi
else
    INSTALL_DIR="${INSTALL_DIR:-/usr/local/go}"
    if [[ "$EUID" -ne 0 ]]; then
        err "系统级安装需要 root 权限。请以 sudo 运行，或添加 --user 参数。"
        exit 1
    fi
fi

# 标准化路径
INSTALL_DIR="$(cd "$(dirname "$INSTALL_DIR")" 2>/dev/null && pwd)/$(basename "$INSTALL_DIR")"

# ==================== 架构检测 ====================
detect_arch() {
    local machine
    machine=$(uname -m)
    case "$machine" in
        x86_64|amd64)  echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        armv7l|armv6l) echo "armv6l" ;;
        i386|i686)     echo "386" ;;
        *)             echo "$machine" ;;
    esac
}

ARCH="${ARCH:-$(detect_arch)}"
info "检测到架构: $ARCH"

# ==================== 获取最新版本 ====================
get_latest_version() {
    info "正在查询 Go 最新稳定版..."
    local version
    # 优先使用 JSON API
    version=$(curl -fsSL --max-time 15 "https://go.dev/dl/?mode=json" 2>/dev/null | \
        python3 -c "import sys,json; d=json.load(sys.stdin); print(d[0]['version'])" 2>/dev/null || \
        python -c "import sys,json; d=json.load(sys.stdin); print(d[0]['version'])" 2>/dev/null || \
        true)

    if [[ -z "$version" ]]; then
        # 备用：纯文本 API
        version=$(curl -fsSL --max-time 15 "https://go.dev/VERSION?m=text" 2>/dev/null | head -n1 | tr -d '\r')
    fi

    if [[ -z "$version" ]]; then
        err "无法获取最新版本号，请检查网络或手动指定版本: -v 1.24.1"
        exit 1
    fi

    echo "$version"
}

if [[ -z "$TARGET_VERSION" ]]; then
    TARGET_VERSION=$(get_latest_version)
else
    # 规范化版本号（确保带 go 前缀）
    [[ "$TARGET_VERSION" == go* ]] || TARGET_VERSION="go$TARGET_VERSION"
fi

ok "目标版本: $TARGET_VERSION"

# ==================== 下载链接 ====================
FILENAME="${TARGET_VERSION}.linux-${ARCH}.tar.gz"
DOWNLOAD_URL="https://go.dev/dl/${FILENAME}"
TMP_DIR=$(mktemp -d)
TMP_TAR="${TMP_DIR}/${FILENAME}"

info "下载地址: $DOWNLOAD_URL"

# ==================== 幂等检查 ====================
if command -v go &>/dev/null; then
    CURRENT_VER=$(go version 2>/dev/null | awk '{print $3}' || true)
    if [[ "$CURRENT_VER" == "$TARGET_VERSION" ]]; then
        warn "检测到已安装相同版本 ($TARGET_VERSION)，跳过安装。"
        warn "当前 Go 路径: $(command -v go)"
        exit 0
    else
        warn "检测到已安装其他版本: $CURRENT_VER"
    fi
fi

# ==================== 下载 ====================
info "正在下载 ${FILENAME} ..."
if command -v wget &>/dev/null; then
    wget -q --show-progress --timeout=120 -O "$TMP_TAR" "$DOWNLOAD_URL" || {
        err "下载失败，请检查网络或架构 (${ARCH}) 是否受支持。"
        rm -rf "$TMP_DIR"
        exit 1
    }
elif command -v curl &>/dev/null; then
    curl -fSL --progress-bar --max-time 120 -o "$TMP_TAR" "$DOWNLOAD_URL" || {
        err "下载失败，请检查网络或架构 (${ARCH}) 是否受支持。"
        rm -rf "$TMP_DIR"
        exit 1
    }
else
    err "需要 wget 或 curl 来下载文件。"
    exit 1
fi
ok "下载完成"

# ==================== 可选：SHA256 校验 ====================
verify_checksum() {
    info "正在获取 SHA256 校验值..."
    local checksums
    checksums=$(curl -fsSL --max-time 30 "https://go.dev/dl/${TARGET_VERSION}.linux-${ARCH}.tar.gz.sha256" 2>/dev/null || true)
    if [[ -n "$checksums" ]]; then
        local expected actual
        expected=$(echo "$checksums" | awk '{print $1}')
        actual=$(sha256sum "$TMP_TAR" | awk '{print $1}')
        if [[ "$expected" == "$actual" ]]; then
            ok "SHA256 校验通过"
        else
            err "SHA256 校验失败！文件可能已损坏。"
            rm -rf "$TMP_DIR"
            exit 1
        fi
    else
        warn "无法获取 SHA256 校验文件，跳过校验"
    fi
}
# 如果网络通畅则开启校验（取消下行注释即可）
# verify_checksum

# ==================== 安装 ====================
# 清理旧版本
if [[ -d "$INSTALL_DIR" ]]; then
    warn "目标目录已存在，正在清理: $INSTALL_DIR"
    rm -rf "$INSTALL_DIR"
fi

mkdir -p "$(dirname "$INSTALL_DIR")"

info "正在解压到 $INSTALL_DIR ..."
tar -C "$(dirname "$INSTALL_DIR")" -xzf "$TMP_TAR"

# 官方 tar.gz 解压后目录名为 go/，如果用户指定了其他名字，需要重命名
EXTRACTED_DIR="$(dirname "$INSTALL_DIR")/go"
if [[ "$EXTRACTED_DIR" != "$INSTALL_DIR" && -d "$EXTRACTED_DIR" ]]; then
    mv "$EXTRACTED_DIR" "$INSTALL_DIR"
fi

if [[ ! -x "$INSTALL_DIR/bin/go" ]]; then
    err "解压后未找到可执行文件，安装可能失败。"
    rm -rf "$TMP_DIR" "$INSTALL_DIR"
    exit 1
fi

ok "解压完成: $INSTALL_DIR"

# ==================== 环境变量配置 ====================
detect_shell_rc() {
    local shell_name="${SHELL##*/}"
    case "$shell_name" in
        zsh)
            [[ -f "$HOME/.zshrc" ]] && echo "$HOME/.zshrc" || echo "$HOME/.zprofile" ;;
        bash)
            if [[ "$OSTYPE" == "darwin"* ]]; then
                [[ -f "$HOME/.bash_profile" ]] && echo "$HOME/.bash_profile" || echo "$HOME/.bashrc"
            else
                [[ -f "$HOME/.bashrc" ]] && echo "$HOME/.bashrc" || echo "$HOME/.bash_profile"
            fi ;;
        fish)
            echo "$HOME/.config/fish/config.fish" ;;
        *)
            echo "$HOME/.profile" ;;
    esac
}

SHELL_RC="${SHELL_RC:-$(detect_shell_rc)}"
GOROOT_LINE="export GOROOT=\"$INSTALL_DIR\""
GOPATH_LINE='export GOPATH="$HOME/go"'
PATH_LINE="export PATH=\"\$GOROOT/bin:\$GOPATH/bin:\$PATH\""

#  fish 语法不同
if [[ "${SHELL##*/}" == "fish" && -f "$SHELL_RC" ]]; then
    GOROOT_LINE="set -gx GOROOT $INSTALL_DIR"
    GOPATH_LINE='set -gx GOPATH $HOME/go'
    PATH_LINE='set -gx PATH $GOROOT/bin $GOPATH/bin $PATH'
fi

# 写入 shell 配置文件
if [[ -f "$SHELL_RC" ]]; then
    # 去重：先移除旧配置
    sed -i.bak '/# === Go Environment ===/d' "$SHELL_RC" 2>/dev/null || true
    sed -i.bak '/GOROOT=.*go/d' "$SHELL_RC" 2>/dev/null || true
    sed -i.bak '/GOPATH=/d' "$SHELL_RC" 2>/dev/null || true
    sed -i.bak '/go\/bin/d' "$SHELL_RC" 2>/dev/null || true

    cat >> "$SHELL_RC" <<EOF

# === Go Environment === (由 install-go.sh 生成)
$GOROOT_LINE
$GOPATH_LINE
$PATH_LINE
EOF
    ok "环境变量已写入: $SHELL_RC"
else
    warn "未检测到 shell 配置文件，请手动添加以下环境变量:"
    echo "  $GOROOT_LINE"
    echo "  $GOPATH_LINE"
    echo "  $PATH_LINE"
fi

# 创建 GOPATH 目录
mkdir -p "$HOME/go"{/src,/pkg,/bin}

# 清理临时文件
rm -rf "$TMP_DIR"

# ==================== 验证 ====================
export GOROOT="$INSTALL_DIR"
export GOPATH="$HOME/go"
export PATH="$GOROOT/bin:$GOPATH/bin:$PATH"

info "正在验证安装 ..."
if "$INSTALL_DIR/bin/go" version; then
    ok "Go 安装成功！"
    echo ""
    echo "  版本:   $TARGET_VERSION"
    echo "  目录:   $INSTALL_DIR"
    echo "  GOPATH: $GOPATH"
    echo "  Shell:  $SHELL_RC"
    echo ""
    echo "请执行以下命令使环境变量生效（或重新登录）："
    echo "  source $SHELL_RC"
    echo ""
else
    err "验证失败，请检查安装日志。"
    exit 1
fi