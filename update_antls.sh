#!/bin/bash
#
# AnyTLS-Go 伺服器一鍵更新腳本 (v4.0.0 修正版)
# 注意: 檔名 update_antls.sh 少了一個 y，是原儲存庫的拼法，
# 修正版維持原檔名，改名建議見檢查報告第 17 項。
# 修正內容對應 anytls 檢查報告的編號，見各處註解。
#
# 功能:
# - 保留現有設定（埠號、密碼存於 /etc/anytls/anytls.env，更新不更動）
# - 下載並安裝最新版本
# - 自動重啟服務，失敗時還原舊版
#

# --- 全域設定 ---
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

# 修正：報告第 14 項（若更新中途失敗且服務已被停止，離開前嘗試把服務
# 重新啟動，避免更新失敗變成服務停擺）
SERVICE_STOPPED=0
cleanup() {
  if [ -n "${TEMP_DIR:-}" ] && [ -d "${TEMP_DIR}" ]; then
    log_info "執行清理操作，刪除暫存目錄 ${TEMP_DIR}"
    rm -rf "${TEMP_DIR}"
  fi
  if [ "$SERVICE_STOPPED" = "1" ]; then
    log_warn "更新未完成，嘗試重新啟動 AnyTLS 服務..."
    systemctl start anytls || log_warn "服務重新啟動失敗，請手動執行 systemctl start anytls"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- 主邏輯開始 ---

# 顯示歡迎資訊
echo "=================================================="
echo "     AnyTLS-Go 一鍵更新腳本 v4.0.0"
echo "=================================================="

# 1. 權限檢查
if [ "$(id -u)" -ne 0 ]; then
  log_error "此腳本需要以 root 使用者權限執行"
fi

# 2. 檢查服務是否已安裝
if [ ! -f "/usr/local/bin/anytls-server" ]; then
  log_error "未偵測到 AnyTLS-Go 的安裝，請先安裝"
fi
if [ ! -f "/etc/systemd/system/anytls.service" ]; then
  log_error "未找到 AnyTLS 服務設定檔，無法更新"
fi
# 修正：報告第 6 項（實際設定在 /etc/anytls/anytls.env，
# ExecStart 裡只有 ${PORT}/${PASSWORD} 佔位符；原版從服務檔解析
# 埠號永遠失敗、密碼會解析到佔位符字面值。更新只需更換二進位，
# 設定檔原地保留，不需解析密碼）
if [ ! -f "/etc/anytls/anytls.env" ]; then
  log_error "未找到 /etc/anytls/anytls.env，無法確認現有設定，已中止更新"
fi
CURRENT_PORT=$(sed -n 's/^PORT=//p' /etc/anytls/anytls.env | head -n1 | tr -d '"')
[ -n "$CURRENT_PORT" ] && log_info "現有設定埠號: $CURRENT_PORT（更新後保持不變）"

# 3. 偵測架構
# 修正：報告第 1 項（原版檔案在此處截斷，case 未寫完就結束，
# bash -n 語法檢查失敗；以下補齊缺失的下載、安裝與重啟流程）
ARCH=$(uname -m)
case "$ARCH" in
  x86_64 | amd64) ARCH_TAG="linux_amd64" ;;
  aarch64 | arm64) ARCH_TAG="linux_arm64" ;;
  *) log_error "不支援的系統架構: $ARCH" ;;
esac
log_info "系統架構: $ARCH ($ARCH_TAG)"

# 4. 取得最新版本並下載（先下載完成才停服務，縮短停機時間）
# 修正：報告第 14 項（原版先停止服務才處理後續，失敗即停擺；
# 改為下載、驗證、解壓全部完成後才停止服務更換二進位）
log_info "取得最新版本..."
API_URL="https://api.github.com/repos/anytls/anytls-go/releases/latest"
# 修正：報告第 24 項（curl 加 -f，HTTP 錯誤直接失敗並給出正確訊息）
API_RESPONSE=$(curl -fsSL --connect-timeout 10 --max-time 30 "$API_URL") || \
  log_error "取得 GitHub API 失敗（網路問題或 API 限流）"
[ -z "$API_RESPONSE" ] && log_error "取得 GitHub API 失敗"

DOWNLOAD_URL=$(printf '%s' "$API_RESPONSE" | grep "browser_download_url" | grep "$ARCH_TAG" | grep "\.zip\"" | cut -d'"' -f4 | head -n1)
[ -z "$DOWNLOAD_URL" ] && log_error "未找到適合 $ARCH_TAG 的下載檔案"
# 修正：報告第 9 項（確認下載來源為 GitHub）
case "$DOWNLOAD_URL" in
  https://github.com/*) ;;
  *) log_error "下載網址來源異常，已中止: $DOWNLOAD_URL" ;;
esac
VERSION=$(printf '%s' "$DOWNLOAD_URL" | grep -oE "[0-9]+\.[0-9]+\.[0-9]+" | head -n1)
log_info "最新版本 v$VERSION"
log_info "下載連結: $DOWNLOAD_URL"

TEMP_DIR=$(mktemp -d)
chmod 700 "$TEMP_DIR"
cd "$TEMP_DIR"
wget -q --show-progress "$DOWNLOAD_URL" -O anytls.zip || log_error "下載失敗"
# 修正：報告第 9 項（若上游提供 .sha256 驗證檔就核對，不符即中止；
# 未提供時明確警告，不假裝已驗證）
if command -v sha256sum &>/dev/null && wget -q "${DOWNLOAD_URL}.sha256" -O anytls.zip.sha256 2>/dev/null; then
  EXPECTED=$(awk '{print $1}' anytls.zip.sha256 | head -n1)
  ACTUAL=$(sha256sum anytls.zip | awk '{print $1}')
  [ "$EXPECTED" = "$ACTUAL" ] || log_error "下載檔案 checksum 不符，已中止更新"
  log_info "checksum 驗證通過"
else
  log_warn "上游未提供 checksum 驗證檔，跳過完整性驗證"
fi
unzip -o anytls.zip > /dev/null
# 修正：報告第 24 項（解壓後確認二進位存在）
[ -f anytls-server ] || log_error "解壓後找不到 anytls-server，上游打包結構可能已變更"

# 5. 備份舊版、停止服務、更換二進位、重啟
# 修正：報告第 14 項（更換前備份舊二進位，新版啟動失敗時自動還原）
BACKUP_FILE="/usr/local/bin/anytls-server.bak"
cp -a /usr/local/bin/anytls-server "$BACKUP_FILE"
log_info "已備份目前版本至 $BACKUP_FILE"

log_info "停止 AnyTLS 服務..."
systemctl stop anytls
SERVICE_STOPPED=1

install -m 755 anytls-server /usr/local/bin/anytls-server
cd /

log_info "啟動 AnyTLS 服務..."
systemctl start anytls
sleep 2
SERVICE_STATUS=$(systemctl is-active anytls || true)
if [ "$SERVICE_STATUS" != "active" ]; then
  log_warn "新版服務啟動失敗，正在還原舊版..."
  journalctl -u anytls -n 20 --no-pager || true
  install -m 755 "$BACKUP_FILE" /usr/local/bin/anytls-server
  systemctl start anytls || true
  SERVICE_STOPPED=0
  log_error "更新失敗，已還原舊版二進位；請依上方日志排查後再試"
fi
SERVICE_STOPPED=0

echo ""
printf '\033[1;32m✅ AnyTLS 更新成功！\033[0m\n'
echo "版本: v$VERSION"
[ -n "$CURRENT_PORT" ] && echo "監聽埠號: $CURRENT_PORT（未變更）"
echo "服務狀態: $SERVICE_STATUS"
echo "舊版備份: $BACKUP_FILE（如確認新版正常，可手動刪除）"
exit 0
