#!/bin/bash
#
# AnyTLS-Go 伺服器一鍵安裝腳本 (v3 修正版)
# 修正內容對應 anytls 檢查報告的編號，見各處註解。
#

set -eo pipefail

# --- 日志函數 ---
# 修正：報告第 18 項（改用 printf，避免 echo -e 解析密碼等輸入中的跳脫字元）
log_info() { printf '\033[32m[INFO]\033[0m %s\n' "$1"; }
log_warn() { printf '\033[33m[WARN]\033[0m %s\n' "$1"; }
log_error() { printf '\033[31m[ERROR]\033[0m %s\n' "$1" >&2; exit 1; }

usage() {
  cat <<'USAGE'
用法: sudo ./install_anytls.sh [--port 埠號] [--password 密碼]

選項:
  --port 埠號       指定監聽埠號 (1-65535)，未指定則互動詢問
  --password 密碼   指定連線密碼，未指定則互動詢問
                    注意: 命令列密碼會出現在程序清單與 shell 歷史中，
                    建議改用互動輸入
  -h, --help        顯示此說明

未實作的選項 (--menu / --tls / --update / --check-status) 會直接報錯，
不會被忽略後進入安裝流程。更新請改用 update_antls.sh，
解除安裝請改用 uninstall_anytls.sh。
USAGE
}

# --- 清理函數 ---
# 修正：報告第 26 項（TEMP_DIR 未設定時不引用；收到 INT/TERM 時先清理再結束）
cleanup() {
  if [ -n "${TEMP_DIR:-}" ] && [ -d "${TEMP_DIR}" ]; then
    log_info "刪除暫存目錄 ${TEMP_DIR}"
    rm -rf "${TEMP_DIR}"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- 參數解析 ---
# 修正：報告第 2 項（實作 README 宣稱的 --port/--password/--help；
# 未支援的選項直接報錯，不再被忽略後進入互動安裝覆寫現有設定）
ARG_PORT=""
ARG_PASSWORD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --port)
      [ $# -ge 2 ] || log_error "--port 需要參數"
      ARG_PORT="$2"; shift 2 ;;
    --password)
      [ $# -ge 2 ] || log_error "--password 需要參數"
      ARG_PASSWORD="$2"; shift 2
      log_warn "--password 會出現在命令列與 shell 歷史中，建議改用互動輸入" ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      log_error "不支援的選項: $1（支援 --port、--password、--help）" ;;
  esac
done

# --- 安裝相依套件 ---
install_dependencies() {
  log_info "安裝必要相依套件 (curl, wget, unzip)..."
  if command -v apt-get &>/dev/null; then
    apt-get update
    apt-get install -y curl wget unzip
  elif command -v dnf &>/dev/null; then
    dnf install -y curl wget unzip
  elif command -v yum &>/dev/null; then
    yum install -y curl wget unzip
  else
    log_error "未偵測到支援的套件管理器 (apt/dnf/yum)"
  fi
}

# --- 取得公網 IP ---
# 修正：報告第 24 項（curl 加 -f，查詢失敗不把錯誤頁當 IP）
get_public_ip() {
  log_info "偵測公網 IP..." >&2
  curl -fsS --max-time 10 https://ipinfo.io/ip 2>/dev/null || \
  curl -fsS --max-time 10 https://api.ipify.org 2>/dev/null || \
  curl -fsS --max-time 10 https://icanhazip.com 2>/dev/null || echo ""
}

# --- 產生隨機密碼 ---
# 修正：報告第 3、20 項（移除寫死的預設密碼備援，產生失敗直接報錯；
# 改用 hex 輸出，避免 pipefail + SIGPIPE 造成兩段輸出串接）
generate_password() {
  if command -v openssl &>/dev/null; then
    openssl rand -hex 12
  elif [ -r /dev/urandom ]; then
    od -An -N12 -tx1 /dev/urandom | tr -d ' \n'
  else
    return 1
  fi
}

# --- 檢查埠號是否已被占用 ---
# 修正：報告第 11 項（安裝前檢查埠號占用；不主動終止占用程序，
# 避免誤殺其他服務，改為報錯請使用者換埠）
port_in_use() {
  if command -v ss &>/dev/null; then
    ss -tlnH "sport = :$1" 2>/dev/null | grep -q .
  elif command -v netstat &>/dev/null; then
    netstat -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1\$"
  else
    return 1
  fi
}

# --- 權限與環境檢查 ---
[ "$(id -u)" -ne 0 ] && log_error "請以 root 使用者執行"
# 修正：報告第 12 項（本腳本需要 systemd；Alpine 等無 systemd 環境
# 直接報錯，不再做到一半才失敗）
if ! command -v systemctl &>/dev/null || [ ! -d /run/systemd/system ]; then
  log_error "需要 systemd 環境（Alpine 預設不支援，請改用 Ubuntu/Debian 或 CentOS/RHEL 系列）"
fi
ARCH=$(uname -m)
case "$ARCH" in
  x86_64|amd64) ARCH_TAG="linux_amd64" ;;
  aarch64|arm64) ARCH_TAG="linux_arm64" ;;
  *) log_error "不支援的系統架構: $ARCH" ;;
esac
log_info "系統架構: $ARCH ($ARCH_TAG)"

install_dependencies

# --- 取得伺服器 IP ---
SERVER_IP=$(get_public_ip)
# 修正：報告第 24 項（驗證回傳的是否為 IPv4 格式）
if ! printf '%s' "$SERVER_IP" | grep -qE '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then
  SERVER_IP=""
fi
[ -z "$SERVER_IP" ] && read -r -p "請輸入伺服器公網 IP: " SERVER_IP
read -r -p "確認使用 IP [$SERVER_IP]? (Y/n): " confirm_ip
[[ "$confirm_ip" =~ ^[nN]$ ]] && read -r -p "請重新輸入伺服器公網 IP: " SERVER_IP
log_info "使用 IP: $SERVER_IP"

# --- 設定埠號和密碼 ---
# 修正：報告第 2、11 項（支援 --port/--password；埠號驗證範圍與占用）
if [ -n "$ARG_PORT" ]; then
  PORT="$ARG_PORT"
else
  read -r -p "請輸入 AnyTLS 監聽埠號 (Enter 隨機產生): " PORT
  if [ -z "$PORT" ]; then
    # 隨機埠號若被占用，最多重抽 5 次
    for _ in 1 2 3 4 5; do
      PORT=$(shuf -i 20000-60000 -n 1 2>/dev/null || od -An -N2 -tu2 /dev/urandom | awk '{print int($1%40000)+20000}')
      port_in_use "$PORT" || break
    done
  fi
fi
case "$PORT" in
  ''|*[!0-9]*) log_error "埠號必須是數字: $PORT" ;;
esac
if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
  log_error "埠號必須介於 1-65535: $PORT"
fi
if port_in_use "$PORT"; then
  log_error "埠號 $PORT 已被其他程序占用，請換一個埠號重新執行"
fi
log_info "使用埠號: $PORT"

if [ -n "$ARG_PASSWORD" ]; then
  PASSWORD="$ARG_PASSWORD"
else
  read -r -sp "請輸入 AnyTLS 密碼 (Enter 隨機產生): " PASSWORD
  echo
fi
if [ -z "$PASSWORD" ]; then
  PASSWORD=$(generate_password) || log_error "無法產生隨機密碼，請手動指定密碼"
  [ -n "$PASSWORD" ] || log_error "無法產生隨機密碼，請手動指定密碼"
fi
# 修正：報告第 11 項（密碼含雙引號或反斜線會破壞 env 檔解析，直接拒絕）
case "$PASSWORD" in
  *'"'*|*'\'*) log_error "密碼不可包含雙引號或反斜線，請換一組密碼" ;;
esac
# 修正：報告第 18 項（安裝過程中不再印出密碼，僅在最後摘要顯示一次）

# --- IP 優先級互動 ---
echo
echo "請選擇出站 IP 優先級："
echo "  1) IPv4 優先 (預設)"
echo "  2) IPv6 優先"
echo "  3) 僅 IPv4（停用系統 IPv6）"
echo "  4) 僅 IPv6（注意：AnyTLS 目前只監聽 IPv4，選此項客戶端將無法連入）"
read -r -p "選擇 [1-4] (預設: 1): " IP_PREF
IP_PREF=${IP_PREF:-1}
# 修正：報告第 25 項（驗證選項輸入）
case "$IP_PREF" in
  1|2|3|4) ;;
  *) log_error "無效的選項: $IP_PREF（請輸入 1-4）" ;;
esac

apply_ip_preference() {
  # 修正：報告第 7、19 項（gai.conf 修改加上標記區塊，重跑安裝不重複附加，
  # 解除安裝時可依標記清除；備份路徑加引號）
  if [ -f /etc/gai.conf ]; then
    cp -- /etc/gai.conf "/root/gai.conf.bak.$(date +%s)"
    sed -i '/^# anytls:/,/^# anytls-end/d' /etc/gai.conf
  fi
  case "$1" in
    1) # IPv4 優先
      {
        echo "# anytls: IPv4 優先"
        echo "precedence ::ffff:0:0/96  100"
        echo "# anytls-end"
      } >> /etc/gai.conf
      # 修正：報告第 25 項（sysctl 失敗只警告，不中斷整個安裝）
      sysctl -w net.ipv6.conf.all.disable_ipv6=0 >/dev/null || log_warn "sysctl 設定失敗（容器環境常見），略過"
      sysctl -w net.ipv6.conf.default.disable_ipv6=0 >/dev/null || log_warn "sysctl 設定失敗（容器環境常見），略過"
      ;;
    2) # IPv6 優先
      {
        echo "# anytls: IPv6 優先"
        echo "precedence ::/0  100"
        echo "precedence ::ffff:0:0/96  10"
        echo "# anytls-end"
      } >> /etc/gai.conf
      ;;
    3) # 僅 IPv4
      log_warn "將停用整台伺服器的 IPv6（解除安裝時會移除此設定）"
      cat > /etc/sysctl.d/99-anytls-disable-ipv6.conf <<EOF
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
EOF
      sysctl --system >/dev/null || log_warn "sysctl 重新載入失敗，請重開機後確認 IPv6 已停用"
      ;;
    4) # 僅 IPv6
      # 修正：報告第 4 項（移除 iptables -F，不再清空所有防火牆規則；
      # 明確警告 AnyTLS 只監聽 IPv4，此選項會讓客戶端無法連入）
      log_warn "警告：AnyTLS 目前只監聽 IPv4，僅 IPv6 模式將導致客戶端無法連入"
      log_warn "此選項會封鎖所有 IPv4 出站流量（解除安裝時會移除這些規則）"
      read -r -p "確認繼續？ (y/N): " confirm
      [[ "$confirm" =~ ^[yY]$ ]] || { log_info "略過 IP 優先級設定"; return; }
      sysctl -w net.ipv6.conf.all.disable_ipv6=0 >/dev/null || log_warn "sysctl 設定失敗（容器環境常見），略過"
      sysctl -w net.ipv6.conf.default.disable_ipv6=0 >/dev/null || log_warn "sysctl 設定失敗（容器環境常見），略過"
      for proto in tcp udp; do
        iptables -C OUTPUT -p "$proto" -j DROP 2>/dev/null || \
          iptables -A OUTPUT -p "$proto" -j DROP
      done
      ;;
  esac
}

apply_ip_preference "$IP_PREF"

# --- 取得最新版本 ---
log_info "取得最新版本..."
API_URL="https://api.github.com/repos/anytls/anytls-go/releases/latest"
# 修正：報告第 24 項（curl 加 -f，HTTP 錯誤直接失敗並給出正確訊息）
API_RESPONSE=$(curl -fsSL --connect-timeout 10 --max-time 30 "$API_URL") || \
  log_error "取得 GitHub API 失敗（網路問題或 API 限流）"
[ -z "$API_RESPONSE" ] && log_error "取得 GitHub API 失敗"

DOWNLOAD_URL=$(printf '%s' "$API_RESPONSE" | grep "browser_download_url" | grep "$ARCH_TAG" | grep "\.zip\"" | cut -d'"' -f4 | head -n1)
[ -z "$DOWNLOAD_URL" ] && log_error "未找到適合 $ARCH_TAG 的下載檔案"
# 修正：報告第 9 項（確認下載來源為 GitHub，避免 API 回應被竄改時下載不明檔案）
case "$DOWNLOAD_URL" in
  https://github.com/*) ;;
  *) log_error "下載網址來源異常，已中止: $DOWNLOAD_URL" ;;
esac

# 修正：報告第 24 項（VERSION 只取第一個比對結果，避免多行輸出）
VERSION=$(printf '%s' "$DOWNLOAD_URL" | grep -oE "[0-9]+\.[0-9]+\.[0-9]+" | head -n1)
log_info "版本 v$VERSION"
log_info "下載連結: $DOWNLOAD_URL"

# --- 下載與安裝 ---
TEMP_DIR=$(mktemp -d)
chmod 700 "$TEMP_DIR"
cd "$TEMP_DIR"
wget -q --show-progress "$DOWNLOAD_URL" -O anytls.zip || log_error "下載失敗"
# 修正：報告第 9 項（若上游提供 .sha256 驗證檔就核對，不符即中止；
# 未提供時明確警告，不假裝已驗證）
if command -v sha256sum &>/dev/null && wget -q "${DOWNLOAD_URL}.sha256" -O anytls.zip.sha256 2>/dev/null; then
  EXPECTED=$(awk '{print $1}' anytls.zip.sha256 | head -n1)
  ACTUAL=$(sha256sum anytls.zip | awk '{print $1}')
  [ "$EXPECTED" = "$ACTUAL" ] || log_error "下載檔案 checksum 不符，已中止安裝"
  log_info "checksum 驗證通過"
else
  log_warn "上游未提供 checksum 驗證檔，跳過完整性驗證"
fi
unzip -o anytls.zip > /dev/null
# 修正：報告第 24 項（解壓後確認二進位存在，上游改打包結構時給出明確錯誤）
[ -f anytls-server ] || log_error "解壓後找不到 anytls-server，上游打包結構可能已變更"
install -m 755 anytls-server /usr/local/bin/anytls-server
cd /

# --- 建立使用者 ---
# 修正：報告第 27 項（nologin 路徑依系統偵測，不寫死）
if ! id anytls &>/dev/null; then
  NOLOGIN=$(command -v nologin || echo /usr/sbin/nologin)
  useradd -r -s "$NOLOGIN" -d /dev/null anytls
fi

# --- systemd 服務 ---
mkdir -p /etc/anytls
# 修正：報告第 11 項（env 檔密碼加雙引號，避免含空白或 # 的密碼被截斷）
cat > /etc/anytls/anytls.env <<EOV
PORT=$PORT
PASSWORD="$PASSWORD"
EOV
chown root:anytls /etc/anytls /etc/anytls/anytls.env
chmod 0750 /etc/anytls
chmod 0640 /etc/anytls/anytls.env

cat > /etc/systemd/system/anytls.service <<EOF
[Unit]
Description=AnyTLS-Go Server
After=network.target network-online.target
Wants=network-online.target

[Service]
Type=simple
User=anytls
Group=anytls
EnvironmentFile=/etc/anytls/anytls.env
ExecStart=/usr/local/bin/anytls-server -l 0.0.0.0:\${PORT} -p "\${PASSWORD}"
Restart=on-failure
RestartSec=5
LimitNPROC=10000
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ReadWritePaths=/etc/anytls
ProtectHome=yes
PrivateDevices=yes

[Install]
WantedBy=multi-user.target
EOF
# 上方修正：報告第 11 項（ExecStart 密碼加引號防拆字；AmbientCapabilities
# 讓非 root 服務也能綁定 1024 以下埠號）、第 23 項（LimitNOFILE 降至
# 常見系統上限 1048576，避免超過上限導致服務啟動失敗）

# --- 防火牆 ---
# 修正：報告第 8 項（README 宣稱自動配置防火牆、解除安裝也會清理對應規則，
# 安裝端補上實際開放埠號；工具未啟用時明確提醒手動開放）
configure_firewall() {
  if command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -q "^Status: active"; then
    log_info "UFW 已啟用，開放埠號 $PORT/tcp..."
    ufw allow "$PORT/tcp" || log_warn "UFW 規則新增失敗，請手動開放埠號 $PORT/tcp"
  elif command -v firewall-cmd &>/dev/null && firewall-cmd --state 2>/dev/null | grep -q "running"; then
    log_info "firewalld 執行中，開放埠號 $PORT/tcp..."
    firewall-cmd --permanent --add-port="$PORT/tcp" || log_warn "firewalld 規則新增失敗，請手動開放埠號 $PORT/tcp"
    firewall-cmd --reload || log_warn "firewalld 重新載入失敗"
  else
    log_warn "未偵測到啟用中的 UFW/firewalld；若伺服器有防火牆或雲端安全群組，請自行開放埠號 $PORT/tcp"
  fi
}
configure_firewall

systemctl daemon-reload
systemctl enable anytls
# 修正：報告第 13 項（重裝時確實重啟服務套用新版；啟動失敗時印出診斷
# 而不是被 set -e 直接結束）
systemctl restart anytls
sleep 2
SERVICE_STATUS=$(systemctl is-active anytls || true)
if [ "$SERVICE_STATUS" != "active" ]; then
  log_warn "服務啟動失敗，最近的日志如下："
  journalctl -u anytls -n 20 --no-pager || true
  log_error "AnyTLS 服務未成功啟動，請依上方日志排查（常見原因：埠號被占用、設定錯誤）"
fi

echo ""
printf '\033[1;32m✅ AnyTLS 安裝並啟動成功！\033[0m\n'
echo "伺服器 IP: $SERVER_IP"
echo "監聽埠號: $PORT"
echo "連線密碼: $PASSWORD"
echo "版本: v$VERSION"
echo "服務狀態: $SERVICE_STATUS"
echo "管理命令: systemctl start|stop|restart anytls, journalctl -u anytls -f"
exit 0
