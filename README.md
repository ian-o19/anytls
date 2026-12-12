# AnyTLS-Go 一鍵安裝腳本

AnyTLS-Go 伺服器的一鍵安裝、更新與解除安裝腳本。

## 環境需求

- Linux 伺服器，需有 systemd（Ubuntu / Debian，或 CentOS / RHEL 系列；Alpine 預設不支援）
- x86_64 或 arm64 架構
- root 權限

## 安裝

```bash
curl -O https://raw.githubusercontent.com/ian-o19/anytls/main/install_anytls.sh
chmod +x install_anytls.sh
sudo ./install_anytls.sh
```

安裝過程會互動詢問伺服器 IP、監聽埠號與連線密碼；埠號與密碼按 Enter 會隨機產生。

也可以直接指定埠號：

```bash
sudo ./install_anytls.sh --port 8443
```

密碼建議用互動輸入，不要用 `--password` 帶在命令列上（會出現在程序清單與 shell 歷史中）。

安裝完成後會顯示伺服器 IP、埠號與密碼，請自行保存。設定存在 `/etc/anytls/anytls.env`，服務名稱為 `anytls`。

若伺服器有啟用 UFW 或 firewalld，腳本會自動開放所選埠號；雲端主機的安全群組則需自行開放該埠號的 TCP 連線。

## 更新

更新會保留現有埠號與密碼，只更換程式版本：

```bash
curl -O https://raw.githubusercontent.com/ian-o19/anytls/main/update_antls.sh
chmod +x update_antls.sh
sudo ./update_antls.sh
```

> 檔名 `update_antls.sh` 少了一個 y，是沿用原儲存庫的拼法。

## 解除安裝

```bash
curl -O https://raw.githubusercontent.com/ian-o19/anytls/main/uninstall_anytls.sh
chmod +x uninstall_anytls.sh
sudo ./uninstall_anytls.sh
```

解除安裝會停止服務、刪除程式與防火牆規則，並詢問是否保留含密碼的設定目錄 `/etc/anytls`。

## 常用管理命令

```bash
systemctl status anytls     # 查看服務狀態
systemctl restart anytls    # 重新啟動服務
journalctl -u anytls -f     # 即時查看日志
```

## 說明

本儲存庫的腳本經檢查修正，檢查過程與每處修正的理由見 `anytls-檢查報告.md`。
