#!/bin/bash
#
# AnyTLS-Go 伺服器一鍵解除安裝腳本 (v4.0.0 修正版)
# 修正內容對應 anytls 檢查報告的編號，見各處註解。
#
# 功能:
# - 停止並停用 systemd 服務
# - 刪除 systemd 服務檔案
# - 刪除 anytls-server 二進位檔案
# - 刪除為服務建立的 'anytls' 使用者
# - 清理防火牆規則
# - 清理安裝時留下的設定（/etc/anytls、gai.conf、sysctl、iptables）
# - 自動檢查 root 權限
#

# --- 全域設定 ---
# 修正：報告第 13 項相關（加上 pipefail，管線中任一命令失敗都能被察覺）
set -eo pipefail

# --- 函數定義 ---

# 日志函數，帶顏色區分
# 修正：報告第 18 項（改用 printf，避免 echo -e 解析輸入中的跳脫字元）
log_info() {
    printf '\033[32m[INFO]\033[0m %s\n' "$1"
}
log_warn() {
    printf '\033[33m[WARN]\033[0m %s\n' "$1"
}
log_error() {
    printf '\033[31m[ERROR]\033[0m %s\n' "$1" >&2
    exit 1
}

# 偵測作業系統類型
detect_os() {
  log_info "正在偵測作業系統類型..."

  # 偵測是否為 Alpine
  if [ -f /etc/alpine-release ]; then
    OS_TYPE="alpine"
    log_info "偵測到作業系統類型: ${OS_TYPE}"
    return
  fi

  # 偵測是否存在 /etc/os-release 檔案
  if [ -f /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-}"

    case "$OS_ID" in
      "ubuntu"|"debian")
        OS_TYPE="debian"
        ;;
      "centos"|"rocky"|"almalinux"|"rhel"|"fedora")
        OS_TYPE="rhel"
        ;;
      *)
        OS_TYPE="unknown"
        ;;
    esac
  else
    # 嘗試其他偵測方法
    if [ -f /etc/redhat-release ]; then
      OS_TYPE="rhel"
    else
      OS_TYPE="unknown"
    fi
  fi

  log_info "偵測到作業系統類型: ${OS_TYPE}"
}

# 取得安裝時設定的埠號
# 修正：報告第 6、21 項（安裝腳本把埠號存在 /etc/anytls/anytls.env，
# ExecStart 裡只有 ${PORT} 佔位符，從服務檔解析永遠失敗；
# 改為優先讀 env 檔，服務檔解析僅作備援，且不用 GNU grep -P）
get_installed_port() {
  local port=""
  if [ -f /etc/anytls/anytls.env ]; then
    port=$(sed -n 's/^PORT=//p' /etc/anytls/anytls.env | head -n1 | tr -d '"')
  fi
  if [ -z "$port" ] && [ -f /etc/systemd/system/anytls.service ]; then
    port=$(sed -n 's/.*-l[[:space:]]*0\.0\.0\.0:\([0-9][0-9]*\).*/\1/p' \
      /etc/systemd/system/anytls.service | head -n1)
  fi
  printf '%s' "$port"
}

# 清理防火牆規則
cleanup_firewall() {
  log_info "正在清理防火牆規則..."

  PORT=$(get_installed_port)

  if [ -z "$PORT" ]; then
    log_warn "無法確定埠號，跳過防火牆清理"
    return
  fi

  case "$OS_TYPE" in
    "debian")
      # 修正：報告第 22 項（grep "active" 會誤判 "inactive"，
      # 改為比對完整的 Status 行）
      if command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -q "^Status: active"; then
        log_info "正在從 UFW 中刪除規則..."
        ufw delete allow "$PORT/tcp" || true
      fi
      ;;
    "rhel")
      if command -v firewall-cmd &>/dev/null && firewall-cmd --state 2>/dev/null | grep -q "running"; then
        log_info "正在從 firewalld 中刪除規則..."
        firewall-cmd --permanent --remove-port="$PORT/tcp" || true
        firewall-cmd --reload || true
      fi
      ;;
    "alpine")
      log_info "嘗試清理 iptables 規則..."
      if command -v iptables &>/dev/null; then
        iptables -D INPUT -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null || true
        # 儲存規則以便持久化
        if [ -d /etc/iptables ]; then
          iptables-save > /etc/iptables/rules.v4 || true
        fi
      fi
      ;;
    *)
      log_warn "未識別的作業系統類型，跳過防火牆清理"
      ;;
  esac
}

# 清理 TLS 憑證
cleanup_tls() {
  log_info "檢查是否使用了 Let's Encrypt 憑證..."

  # 檢查服務檔案中是否包含憑證設定
  if [ -f /etc/systemd/system/anytls.service ] && grep -q "\-\-cert" /etc/systemd/system/anytls.service; then
    # 修正：報告第 21 項（改用 sed 解析，不依賴 GNU grep -P）
    DOMAIN=$(sed -n 's|.*--cert[[:space:]]*/etc/letsencrypt/live/\([^/]*\)/.*|\1|p' \
      /etc/systemd/system/anytls.service | head -n1)

    if [ -n "$DOMAIN" ]; then
      log_info "偵測到域名: ${DOMAIN}"
      read -r -p "是否要刪除 Let's Encrypt 憑證? (y/n): " delete_cert

      if [[ "$delete_cert" =~ ^[Yy]$ ]]; then
        if command -v certbot &>/dev/null; then
          log_info "正在刪除憑證..."
          certbot delete --cert-name "$DOMAIN" || true
        else
          log_warn "未找到 certbot 命令，無法刪除憑證"
        fi
      else
        log_info "保留憑證，以便將來使用"
      fi
    fi
  else
    log_info "未偵測到使用 Let's Encrypt 憑證"
  fi
}

# 清理安裝時留下的系統設定
# 修正：報告第 7 項（原版未清除以下項目，解除安裝後仍殘留：
# /etc/anytls 含明文密碼、gai.conf 附加行、停用 IPv6 的 sysctl 檔、
# IP 優先級選項 4 加入的 iptables 規則）
cleanup_install_leftovers() {
  # gai.conf 中安裝時附加的標記區塊
  if [ -f /etc/gai.conf ] && grep -q '^# anytls:' /etc/gai.conf; then
    log_info "移除 /etc/gai.conf 中 AnyTLS 的 IP 優先級設定..."
    sed -i '/^# anytls:/,/^# anytls-end/d' /etc/gai.conf
    log_info "安裝前的備份保留在 /root/gai.conf.bak.*，如需還原請手動處理"
  fi

  # 停用 IPv6 的 sysctl 設定（安裝選項 3）
  if [ -f /etc/sysctl.d/99-anytls-disable-ipv6.conf ]; then
    log_info "移除停用 IPv6 的 sysctl 設定並恢復 IPv6..."
    rm -f /etc/sysctl.d/99-anytls-disable-ipv6.conf
    sysctl -w net.ipv6.conf.all.disable_ipv6=0 >/dev/null 2>&1 || true
    sysctl -w net.ipv6.conf.default.disable_ipv6=0 >/dev/null 2>&1 || true
  fi

  # IP 優先級選項 4 加入的 IPv4 出站封鎖規則
  if command -v iptables &>/dev/null; then
    for proto in tcp udp; do
      while iptables -D OUTPUT -p "$proto" -j DROP 2>/dev/null; do
        log_info "已移除 iptables OUTPUT $proto DROP 規則"
      done
    done
  fi
}

# --- 主邏輯開始 ---

# 顯示歡迎資訊
echo "=================================================="
echo "     AnyTLS-Go 一鍵解除安裝腳本 v4.0.0"
echo "=================================================="

# 1. 權限檢查
if [ "$(id -u)" -ne 0 ]; then
    log_error "此腳本需要以 root 使用者權限執行"
fi

# 2. 確認解除安裝
read -r -p "確定要解除安裝 AnyTLS-Go 嗎? (y/n): " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
    log_info "已取消解除安裝"
    exit 0
fi

# 3. 偵測作業系統
detect_os

log_info "開始解除安裝 AnyTLS-Go..."
echo "--------------------------------------------------"

# 4. 清理 TLS 憑證
cleanup_tls

# 5. 停止並停用 systemd 服務
SERVICE_NAME="anytls.service"
if command -v systemctl &>/dev/null && systemctl list-unit-files 2>/dev/null | grep -q "^${SERVICE_NAME}"; then
    log_info "正在停止 AnyTLS 服務..."
    systemctl stop anytls || true
    log_info "正在停用 AnyTLS 服務開機自啟..."
    systemctl disable anytls || true
else
    log_warn "未找到 ${SERVICE_NAME}，跳過服務停止和停用步驟"
fi

# 6. 清理防火牆規則（須在刪除設定檔之前，先讀出埠號）
cleanup_firewall

# 7. 刪除 systemd 服務檔案
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}"
if [ -f "${SERVICE_FILE}" ]; then
    log_info "正在刪除 systemd 服務檔案: ${SERVICE_FILE}"
    rm -f "${SERVICE_FILE}"
else
    log_warn "未找到服務檔案 ${SERVICE_FILE}，跳過刪除"
fi
if command -v systemctl &>/dev/null; then
    log_info "正在重新載入 systemd 設定..."
    systemctl daemon-reload || true
    systemctl reset-failed anytls 2>/dev/null || true
fi

# 8. 刪除二進位檔案
BINARY_FILE="/usr/local/bin/anytls-server"
if [ -f "${BINARY_FILE}" ]; then
    log_info "正在刪除二進位檔案: ${BINARY_FILE}"
    rm -f "${BINARY_FILE}"
else
    log_warn "未找到二進位檔案 ${BINARY_FILE}，跳過刪除"
fi
# 更新腳本留下的備份一併清除
rm -f /usr/local/bin/anytls-server.bak

# 9. 清理安裝時留下的系統設定
cleanup_install_leftovers

# 10. 刪除設定目錄（含明文密碼）
# 修正：報告第 7 項（原版未刪除 /etc/anytls，密碼在解除安裝後仍留在磁碟上）
if [ -d /etc/anytls ]; then
    read -r -p "是否保留設定檔 /etc/anytls（含密碼）以便重裝? (y/N): " keep_config
    if [[ "$keep_config" =~ ^[Yy]$ ]]; then
        log_warn "已保留 /etc/anytls，請注意其中含有明文密碼"
    else
        log_info "正在刪除設定目錄: /etc/anytls"
        rm -rf /etc/anytls
    fi
fi

# 11. 刪除專用使用者與群組
USER_NAME="anytls"
if id "${USER_NAME}" &>/dev/null; then
    log_info "正在刪除專用使用者: ${USER_NAME}"
    userdel "${USER_NAME}" || true
    groupdel "${USER_NAME}" 2>/dev/null || true
else
    log_warn "未找到使用者 ${USER_NAME}，跳過刪除"
fi

echo "--------------------------------------------------"
log_info "✅ AnyTLS-Go 解除安裝完成！"
echo ""

exit 0
