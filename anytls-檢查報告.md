# bruce019/anytls 腳本檢查報告

- 檢查日期：2026-12-12
- 檢查對象：GitHub 公開儲存庫 `bruce019/anytls` 的 `README.md`、`install_anytls.sh`、`uninstall_anytls.sh`、`update_antls.sh`（2026-12-12 當日讀取的最新版本）
  - README.md（227 行）、install_anytls.sh（193 行）、uninstall_anytls.sh（215 行）、update_antls.sh（88 行）
- 檢查方法：靜態對照檢查。逐行閱讀四個檔案，交叉比對 README 宣稱與腳本實際行為、三支腳本彼此的路徑／服務名稱／設定位置是否一致，並對三支腳本執行 `bash -n` 語法檢查。**未實際執行任何腳本**，未在任何伺服器上安裝、移除或更新。
- 工具限制：檢查環境未安裝 shellcheck，本次未執行 shellcheck，僅以人工閱讀與 `bash -n` 為準。
- 結果總覽：共發現 **28 項問題**——高嚴重程度 5 項、中 10 項、低 13 項。另列出「檢查過且未發現問題」的項目於文末。
- 修正版：同目錄下的 `install_anytls.sh`、`uninstall_anytls.sh`、`update_antls.sh` 為修正版，保留原有用途與操作方式，每處修正都有註解對應本報告編號（例如「修正：報告第 3 項」），三支皆已通過 `bash -n`。修正版訊息文字已改為繁體中文。**修正版僅供確認，未發布、未送出任何變更，儲存庫本身未被更動。**

---

## 高嚴重程度

### 第 1 項：update_antls.sh 檔案截斷，根本無法執行，且會先停掉服務才報錯

- 出處：`update_antls.sh` 第 88 行（檔案結尾）
- 問題：檔案在架構偵測的 `case` 敘述中途結束（最後一行是 `*) log_error`，後面什麼都沒有）。`bash -n` 語法檢查直接失敗（unexpected end of file）。更糟的是 bash 執行腳本時會先跑完前面完整的命令——包括第 81 行的 `systemctl stop anytls`——然後才在截斷處報錯結束。也就是說，執行這支更新腳本的實際結果是：服務被停掉、沒有更新、沒有重啟，服務就此停擺。下載、安裝、重啟的邏輯整段缺失。
- 建議修正：補齊缺失的流程（架構偵測完成 → 下載新版 → 更換二進位 → 重啟服務），並確保失敗時服務能恢復。
- 修正版處理：已補齊完整更新流程，並加入失敗還原機制（見第 14 項）。

### 第 2 項：README 宣稱的指令選項 install 完全未實作，傳入會被忽略並直接進入互動安裝

- 出處：`README.md` 第 42–69 行（`--port`、`--password`、`--tls`、`--menu`、`--help`、`--update`、`--check-status`）對照 `install_anytls.sh` 全文（無任何參數解析）
- 問題：install 腳本完全不處理命令列參數，傳入任何選項都會被默默忽略，然後直接進入互動安裝流程。最危險的是 README 教使用者用 `sudo ./install_anytls.sh --update` 更新——實際執行會重新安裝一遍，覆寫現有設定與密碼，使用者還以為自己在更新。`--menu`、`--tls`、`--check-status` 同理。
- 建議修正：實作 `--port`、`--password`、`--help`；未支援的選項直接報錯並說明，絕不默默忽略。README 中未實作的功能宣稱應一併刪除或標明（見第 15 項）。
- 修正版處理：已實作 `--port`、`--password`、`--help`，其他選項一律報錯中止。

### 第 3 項：隨機密碼產生失敗時，使用寫死的預設密碼

- 出處：`install_anytls.sh` 第 68 行
- 問題：密碼產生邏輯是「/dev/urandom → openssl → 寫死的預設密碼字串」三段備援。若前兩者都失敗（例如精簡環境缺 openssl 且 urandom 讀取異常），密碼會變成一個寫死在公開儲存庫裡、人人都看得到的預設值，服務等於沒有密碼保護，而且使用者不會被告知。依檢查約定，本報告不複述該預設值內容。
- 建議修正：移除寫死備援；隨機產生失敗時直接報錯中止，請使用者手動指定密碼。
- 修正版處理：已移除，改用 openssl / /dev/urandom 產生 hex 密碼，失敗即報錯。

### 第 4 項：IP 優先級選項 4 執行 `iptables -F` 清空所有防火牆規則，且與服務監聽方式矛盾

- 出處：`install_anytls.sh` 第 102–111 行（選項 4）、第 163 行（ExecStart 監聽 `0.0.0.0`）
- 問題：兩個問題疊在一起。其一，選項 4 先執行 `iptables -F`，把伺服器上**所有**既有防火牆規則全部清空（包括使用者自己設的 SSH 保護、其他服務規則），且無法復原。其二，AnyTLS 服務只監聽 IPv4（`0.0.0.0`），選項 4 卻封鎖所有 IPv4 出站流量——選了這個選項，客戶端根本連不進來，功能本身自相矛盾。README 完全沒提這個 IP 優先級功能，使用者無從得知風險。
- 建議修正：移除 `iptables -F`；加入規則前先檢查是否已存在；明確警告此選項會讓客戶端無法連入。長遠應讓服務支援 IPv6 監聽或移除此選項。
- 修正版處理：已移除清空規則的動作，規則改為先檢查再加入，並加上明確警告文字；解除安裝時會移除這些規則（見第 7 項）。

### 第 5 項：README 的下載網址指向別人的儲存庫，不是 bruce019/anytls

- 出處：`README.md` 第 39、68、201 行
- 問題：README 的一鍵安裝／解除安裝指令下載的是 `mingmenmama/anytls` 的腳本，「項目源」連結也指向該儲存庫。使用者照 README 操作，拿到的不是這個儲存庫的版本；bruce019 在這裡做的任何修改（包括本次修正若被採用）使用者都拿不到。反過來說，若上游儲存庫被竄改，這裡的使用者也會直接受害。
- 建議修正：將 README 所有下載網址與專案連結改為 `bruce019/anytls`；若本意是同步上游，應在 README 明確說明兩者的關係。
- 修正版處理：README 不在本次修正版範圍內，需由儲存庫擁有者自行更正（見文末「README 建議修正清單」）。

---

## 中嚴重程度

### 第 6 項：設定檔位置三支腳本不一致，uninstall／update 從服務檔解析埠號密碼永遠失敗

- 出處：`install_anytls.sh` 第 144–163 行（設定寫入 `/etc/anytls/anytls.env`，服務檔用 EnvironmentFile 載入，ExecStart 裡只有 `${PORT}`、`${PASSWORD}` 佔位符）對照 `uninstall_anytls.sh` 第 74 行、`update_antls.sh` 第 58–63 行（從 ExecStart 文字解析埠號與密碼）
- 問題：install 把實際埠號密碼存在 env 檔，服務檔裡只有佔位符。uninstall 用正則從 ExecStart 抓埠號，抓不到數字，永遠判定「無法確定埠號」而跳過防火牆清理。update 同樣抓不到埠號（會要求手動輸入），密碼則會抓到佔位符字面值 `${PASSWORD}`——非空字串，所以不會要求手動輸入，而是默默把錯誤的「密碼」當成現有設定保留下來。
- 建議修正：以 `/etc/anytls/anytls.env` 為設定來源，uninstall／update 都改讀 env 檔；update 其實只需更換二進位、原地保留設定，根本不需要解析密碼。
- 修正版處理：uninstall 改讀 env 檔取得埠號（服務檔解析僅作備援）；update 不再解析密碼，設定原地保留。

### 第 7 項：uninstall 清理不完整，含明文密碼的設定檔與系統修改全部殘留

- 出處：`uninstall_anytls.sh` 全文對照 `install_anytls.sh` 第 82–111、143–150 行
- 問題：install 建立了以下東西，uninstall 一樣都沒清：
  - `/etc/anytls/` 目錄與 `anytls.env`——**裡面有明文密碼**，解除安裝後仍留在磁碟上；
  - `/etc/gai.conf` 附加的 IP 優先級行（以及 `/root/gai.conf.bak.*` 備份）；
  - `/etc/sysctl.d/99-anytls-disable-ipv6.conf`——選過「僅 IPv4」的使用者，解除安裝後整台伺服器 IPv6 仍然被停用；
  - IP 優先級選項 4 加入的 iptables OUTPUT DROP 規則——IPv4 出站繼續被封鎖。
- 建議修正：uninstall 應逐項清除 install 建立的所有檔案與系統修改；含密碼的設定檔預設刪除，如要保留應詢問並警告。
- 修正版處理：已補齊上述清理；`/etc/anytls` 會詢問是否保留，預設刪除並警告含明文密碼。gai.conf 備份檔保留並提示手動還原。

### 第 8 項：install 從未設定防火牆，與 README 宣稱及 uninstall 的清理動作對不上

- 出處：`README.md` 第 17–20、88–96 行（宣稱自動配置 UFW／firewalld／iptables）對照 `install_anytls.sh` 全文（無任何防火牆設定）、`uninstall_anytls.sh` 第 70–109 行（嘗試清理防火牆規則）
- 問題：README 宣稱依系統自動配置防火牆，uninstall 也認真寫了清理邏輯，但 install 從頭到尾沒有開過任何埠。在 UFW 已啟用或雲端主機有安全群組的環境，安裝會顯示成功、服務也在跑，但外面連不進來，使用者只能自己猜。
- 建議修正：install 偵測到啟用中的 UFW／firewalld 時實際開放服務埠；偵測不到時明確提醒使用者自行開放（含雲端安全群組）。
- 修正版處理：已補上 UFW／firewalld 開放埠號邏輯，未偵測到時印出提醒。

### 第 9 項：下載的二進位未做任何完整性驗證，就以 root 安裝執行

- 出處：`install_anytls.sh` 第 123–136 行（`update_antls.sh` 補齊後同理）
- 問題：腳本從 GitHub API 取得下載網址、wget 下載 zip、解壓後直接 `install -m 755` 到 `/usr/local/bin` 並以 systemd 服務執行，全程沒有 checksum 或簽章驗證。下載網址本身也是用 grep 從 API 回應裡撈的，沒有確認來源網域。任何中間環節被竄改（API 回應、傳輸、發佈資產），都會變成以服務身分執行的任意程式碼。
- 建議修正：確認下載網址屬於 github.com；若上游提供 checksum 檔就核對，不符即中止；上游未提供時明確警告而非假裝已驗證。長遠建議上游發佈時附 checksum 或簽章。
- 修正版處理：已加入網域確認與 `.sha256` 驗證檔的機會性核對，未提供時印出警告。

### 第 10 項：密碼出現在程序命令列，本機任何使用者都看得到

- 出處：`install_anytls.sh` 第 163 行（ExecStart 以 `-p ${PASSWORD}` 傳密碼）
- 問題：密碼寫在服務的命令列參數裡，本機任何使用者執行 `ps aux` 或讀 `/proc/<pid>/cmdline` 都能直接看到完整密碼，不需要 root。env 檔權限設得再嚴（0640）也擋不住這一條。
- 建議修正：若 anytls-server 支援從設定檔或環境變數讀密碼，應改用該方式；若只支援命令列參數，此風險無法在腳本層面消除，應在 README 明確告知使用者（單人使用的 VPS 風險較低，多人共用主機不適合）。
- 修正版處理：腳本層面無法消除，維持原傳遞方式（僅加上引號防拆字，見第 11 項）；列為殘餘風險，請在 README 註明。

### 第 11 項：埠號與密碼輸入未驗證，README 宣稱的「智能端口衝突處理」未實作

- 出處：`install_anytls.sh` 第 62–69、144–163 行；`README.md` 第 12–15、73–84 行
- 問題：
  - 埠號不驗證：輸入非數字、0、超過 65535 都照單全收，寫進設定後服務啟動失敗；
  - 埠號已被占用不檢查：README 宣稱會偵測占用、顯示占用程序、提供三種解法，實際上完全沒有，服務直接啟動失敗；
  - 埠號小於 1024 時，服務以非 root 使用者 anytls 執行，綁定會被拒絕；
  - 密碼含空白、`#` 等字元時，env 檔解析會截斷或誤讀；ExecStart 的 `${PASSWORD}` 未加引號，systemd 展開時會依空白拆字，密碼含空白就變成多個參數。
- 建議修正：驗證埠號為 1–65535 數字；安裝前檢查占用並明確報錯（不建議自動終止占用程序，容易誤殺）；unit 加 `AmbientCapabilities=CAP_NET_BIND_SERVICE` 讓非 root 服務可綁低埠；env 檔密碼加引號、ExecStart 密碼加引號；拒絕含雙引號／反斜線的密碼。
- 修正版處理：以上皆已實作。埠號被占用時報錯請換埠，不主動終止占用程序。

### 第 12 項：README 宣稱支援 Alpine Linux，install 實際上完全跑不起來

- 出處：`README.md` 第 10、96、210 行對照 `install_anytls.sh` 第 1 行（bash）、第 20–32 行（僅 apt/dnf/yum，無 apk）、第 140 行（useradd）、第 179–180 行（systemctl）
- 問題：Alpine 預設沒有 bash、沒有 apt/dnf/yum、沒有 useradd（是 adduser）、沒有 systemd（是 OpenRC）。install 在 Alpine 上第一步就失敗。uninstall 寫了 Alpine 分支、README 還寫了 Alpine 的 iptables 配置表，但安裝端根本不存在對應實作。「適合容器化部署」的宣稱同理：一般容器沒有 systemd，腳本後段必定失敗，而且失敗前已經改了 gai.conf、sysctl 等系統設定。
- 建議修正：二選一——真的實作 Alpine／OpenRC 支援，或從 README 移除 Alpine 宣稱，並在 install 開頭偵測 systemd 環境、缺失時直接報錯，不要做到一半才失敗。
- 修正版處理：install 開頭加入 systemd 環境檢查，無 systemd 直接報錯說明；README 宣稱請自行更正。

### 第 13 項：服務啟動失敗時無診斷訊息；重裝不會重啟已在跑的服務

- 出處：`install_anytls.sh` 第 179–191 行
- 問題：兩個問題。其一，`SERVICE_STATUS=$(systemctl is-active anytls)` 在服務失敗時回傳非零，配合 `set -e` 腳本直接結束，成功／失敗摘要與任何排查提示都印不出來，使用者只看到腳本無聲消失。其二，重裝或覆寫安裝時用 `systemctl enable --now`，服務若已在執行就不會重啟，舊版二進位與舊設定繼續跑，腳本卻宣稱「安裝並啟動成功」並顯示新版號。
- 建議修正：`is-active` 結果以 `|| true` 承接，失敗時印出最近日志與排查提示；安裝後一律 `restart` 確保新版生效。
- 修正版處理：已改為 enable + restart，啟動失敗時印出 journalctl 最近 20 行再報錯。

### 第 14 項：update 先停止服務才處理後續，失敗即停擺且無還原機制

- 出處：`update_antls.sh` 第 79–81 行（停止服務在下載邏輯之前；下載邏輯本身缺失，見第 1 項）
- 問題：即使把截斷的部分補上，原設計也是先停服務、再下載安裝，中間任何一步失敗（網路、解壓、權限）服務就停在那裡，沒有還原舊版的機制，也沒有「離開時把服務拉回來」的保護。標頭宣稱「保留現有配置」，但實際只把 ExecStart 抓進變數解析，沒有備份任何檔案。
- 建議修正：先完成下載、驗證、解壓，最後才停服務更換二進位；更換前備份舊二進位，新版啟動失敗自動還原；trap 保護確保中途離開時服務被重新啟動。
- 修正版處理：以上皆已實作。

### 第 15 項：README 宣稱的多項功能皆未實作，uninstall／update 的 TLS 處理是死碼

- 出處：`README.md` 第 17–30、121–194 行對照三支腳本全文
- 問題：以下 README 宣稱的功能在三支腳本中都不存在：Let's Encrypt 憑證申請與自動續期、互動式管理選單（含選項 5 查看連線資訊、選項 6 設定憑證、選項 9 故障排除向導）、QR Code 產生、連線字串產生、即時狀態監控與日志分析、線上版本檢查與更新提示、相容性檢查。uninstall 的憑證清理、update 的 TLS 參數解析因此永遠不會觸發，是對著不存在的功能寫的死碼。使用者照 README 操作只會得到「選項被忽略後開始安裝」（見第 2 項）。
- 建議修正：README 只寫腳本真的有的功能；未實作的功能 either 實作、either 從 README 移除。版本日誌 v4.0.0 列的功能與 install v3 的實際內容差距最大，優先處理。
- 修正版處理：腳本未新增這些功能（超出修正範圍）；README 請依文末清單更正。

---

## 低嚴重程度

### 第 16 項：版本號不一致

- 出處：`README.md` 第 207 行（v4.0.0）、`install_anytls.sh` 第 3 行（v3）、`uninstall_anytls.sh` 第 3 行（v4.0.0）、`update_antls.sh` 第 3 行（v4.0.0）
- 問題：README 與 uninstall／update 標 v4.0.0，install 標 v3。實際內容也確實是 install 較舊（缺 README v4 日誌宣稱的功能）。使用者無從判斷自己拿到的是哪一版。
- 建議修正：統一版本標示，功能對齊後再一起升版。
- 修正版處理：標頭改為「v3 修正版／v4.0.0 修正版」保留原版號供對照，正式版號請擁有者決定。

### 第 17 項：update_antls.sh 檔名拼字少一個 y，且 README 未提及此腳本

- 出處：檔名 `update_antls.sh`；`README.md` 第 60–69 行（更新方式只寫 install --update）
- 問題：檔名是 `antls` 而非 `anytls`，容易打錯、也顯得不專業。README 完全沒提到這支更新腳本，使用者不知道它的存在。
- 建議修正：改名為 `update_anytls.sh`（注意：改名會讓既有使用者的舊連結失效，建議改名後在 README 說明，或保留舊檔名一段時間）；README 補上更新腳本的下載與使用方式。
- 修正版處理：依約定維持原檔名未擅自改名，僅在腳本標頭註明。

### 第 18 項：密碼在安裝過程中多次印到終端，log 函數用 echo -e 解析跳脫字元

- 出處：`install_anytls.sh` 第 9–11、69、188 行
- 問題：密碼在設定完成時印一次（第 69 行）、最後摘要再印一次（第 188 行）。終端捲動紀錄、螢幕錄影、自動化執行日志都會留下密碼。最後摘要顯示密碼是必要的（使用者要拿去設定客戶端，README 也如此宣稱），但中途那次沒有必要。另外 log 函數用 `echo -e`，密碼若含 `\n`、`\t` 等字面序列會被解析成控制字元，印出來的與實際密碼不一致，容易誤導。
- 建議修正：移除中途的密碼輸出，只在最後摘要顯示一次；log 函數改用 printf。
- 修正版處理：已移除中途輸出，三支腳本 log 函數皆改 printf。

### 第 19 項：gai.conf 每次安裝重複附加，備份檔在 /root 累積

- 出處：`install_anytls.sh` 第 82–94 行
- 問題：IP 優先級設定每次執行安裝都往 `/etc/gai.conf` 尾端附加一份，不檢查是否已存在；重裝幾次就疊幾份，優先級結果取決於最後一份，難以預期。備份檔 `/root/gai.conf.bak.<時間戳>` 每次產生一個、永不清理；備份路徑的 `$(date +%s)` 未加引號（目前無空白所以沒出事，屬寫法不嚴謹）。
- 建議修正：附加前先移除舊的 anytls 標記區塊；備份路徑加引號。
- 修正版處理：gai.conf 修改改為標記區塊（`# anytls:` 至 `# anytls-end`），重跑先刪舊區塊再寫入；備份路徑已加引號。

### 第 20 項：隨機密碼管線因 pipefail 與 SIGPIPE 可能串接兩段輸出

- 出處：`install_anytls.sh` 第 68 行
- 問題：`head /dev/urandom | tr -dc 'A-Za-z0-9' | head -c16` 中，`head -c16` 取滿 16 字元就結束，`tr` 繼續寫入時收到 SIGPIPE；配合 `set -o pipefail`，整條管線被判定失敗，於是 `||` 後面的 openssl 備援也跟著執行，兩段輸出串接成一組更長的密碼。密碼本身仍是隨機的，安全性無虞，但長度不可預期、行為難以理解，也讓第 3 項的寫死備援更容易被誤觸發。
- 建議修正：改用定長輸出方式產生密碼（如 `openssl rand -hex` 或 `od` 讀固定位元組），避免管線提早關閉。
- 修正版處理：已改為 hex 定長產生（見第 3 項）。

### 第 21 項：grep -oP 為 GNU grep 專屬，Alpine／busybox 無法使用

- 出處：`uninstall_anytls.sh` 第 74、117 行；`update_antls.sh` 第 61–63 行
- 問題：`-P`（PCRE）只有 GNU grep 支援，busybox grep 沒有。uninstall 明明寫了 Alpine 分支，卻用了 Alpine 上不存在的 grep 選項，在 Alpine 上會直接報錯（配合 set -e 可能中斷解除安裝）。
- 建議修正：改用 sed 等可攜寫法解析。
- 修正版處理：三支腳本的解析皆已改為 sed，不再使用 `grep -oP`。

### 第 22 項：UFW 狀態檢查 grep "active" 會誤判 "inactive"

- 出處：`uninstall_anytls.sh` 第 83 行
- 問題：`ufw status` 未啟用時輸出 `Status: inactive`，同樣包含字串 `active`，檢查永遠通過，於是對未啟用的 UFW 也執行刪除規則（有 `|| true` 兜底，實際危害小，但邏輯錯誤）。
- 建議修正：比對完整行 `^Status: active`。
- 修正版處理：已修正，install 新增的防火牆偵測也用同樣寫法。

### 第 23 項：LimitNOFILE=1000000 可能超過系統上限導致服務啟動失敗

- 出處：`install_anytls.sh` 第 167 行
- 問題：許多系統的 `fs.nr_open` 上限是 1048576，但部分環境（舊核心、容器、受限的 systemd 設定）上限更低；unit 要求的 LimitNOFILE 超過上限時，服務可能直接啟動失敗且錯誤訊息不直觀。
- 建議修正：降至常見上限 1048576，或依系統實際值調整。
- 修正版處理：已改為 1048576。

### 第 24 項：下載與解析的健壯性不足

- 出處：`install_anytls.sh` 第 35–40、120–136 行
- 問題：多個小點——公網 IP 查詢用 `curl -s` 不加 `-f`，服務回錯誤頁時會把 HTML 當 IP 顯示；GitHub API 同樣不加 `-f`，被限流（403）時錯誤訊息誤導為「未找到適合的下載檔案」；VERSION 用 `grep -oE` 可能抓到網址中多個版本樣字串，變成多行輸出；解壓後不確認 `anytls-server` 是否存在，上游若改打包結構，錯誤會出現在 `install` 那一步且訊息難懂。
- 建議修正：curl 加 `-fsS`；IP 回傳驗證格式；VERSION 只取第一個比對；解壓後確認二進位存在。
- 修正版處理：以上皆已實作（update 同步處理）。

### 第 25 項：IP 優先級選項未驗證輸入，sysctl 失敗會中斷整個安裝

- 出處：`install_anytls.sh` 第 78–115 行
- 問題：輸入 1–4 以外的值（例如打錯字）時 `case` 直接落空、默默不做任何設定，使用者以為設定好了。`sysctl -w` 在容器或受限環境會失敗，配合 `set -e` 整支安裝中斷，但此時相依套件已裝、部分系統設定已改，處於半完成狀態。
- 建議修正：驗證選項輸入；sysctl 失敗只警告不中斷。
- 修正版處理：已加入輸入驗證，sysctl 失敗改為警告略過。

### 第 26 項：cleanup trap 引用未設定變數，訊號處理不完整

- 出處：`install_anytls.sh` 第 14–17 行（對照 `update_antls.sh` 第 28–35 行寫法較正確）
- 問題：cleanup 在 TEMP_DIR 賦值（第 131 行）之前就可能被觸發，引用未設定變數目前靠「沒開 set -u」僥倖沒事；`trap cleanup EXIT INT TERM` 中 INT／TERM 觸發後腳本不必然結束，可能清理完暫存目錄又繼續往下跑，後續步驟在暫存目錄已被刪除的情況下執行。
- 建議修正：`${TEMP_DIR:-}` 防護；INT／TERM 改為清理後明確結束（exit 130／143）。
- 修正版處理：三支腳本皆已統一此寫法。

### 第 27 項：nologin 路徑寫死 /usr/sbin/nologin

- 出處：`install_anytls.sh` 第 140 行
- 問題：部分發行版 nologin 在 `/sbin/nologin`。merged-usr 系統通常有符號連結所以多半沒事，但寫死路徑在非 merged-usr 環境會讓 useradd 建立出 shell 不存在的帳號。
- 建議修正：以 `command -v nologin` 偵測實際路徑。
- 修正版處理：已改為動態偵測。

### 第 28 項：README 的 wget 下載後直接 sudo 執行，無完整性驗證說明

- 出處：`README.md` 第 39、68 行
- 問題：「下載腳本 → chmod +x → sudo 執行」是一鍵安裝的常見模式，但 README 沒有提醒使用者先檢視腳本內容、也沒有提供 checksum 讓使用者核對下載到的檔案。加上第 5 項的網址指向他人儲存庫，風險疊加。
- 建議修正：README 加上「執行前建議先檢視腳本內容」的提醒；發佈時附腳本 checksum 供核對。
- 修正版處理：README 不在本次修正版範圍，需擁有者更正。

---

## 檢查過且未發現問題的項目

- **三支腳本的 shebang**：皆為 `#!/bin/bash`，正確（Alpine 無 bash 的問題見第 12 項，屬宣稱與實作不一致，非 shebang 本身錯誤）。
- **bash -n 語法檢查**：install、uninstall 通過；update 不通過（見第 1 項）。修正版三支皆通過。
- **root 權限檢查**：三支都有，install 在安裝相依套件前檢查，順序正確。
- **核心識別一致**：服務名稱 `anytls`、二進位路徑 `/usr/local/bin/anytls-server`、專用使用者 `anytls`，三支腳本一致（設定檔位置不一致見第 6 項）。
- **非 root 執行服務**：README 宣稱屬實，install 建立專用系統使用者並以其身分跑服務。
- **檔案權限**：`/etc/anytls` 0750、env 檔 0640（root:anytls）、暫存目錄 700、二進位 755；全程無 `chmod 777` 或過寬權限。
- **TLS 驗證**：無 `curl -k`／`--insecure`；所有下載與 API 查詢皆走 HTTPS。
- **curl | bash**：腳本內部無此模式（README 的下載執行模式見第 28 項）。
- **rm -rf 使用**：僅用於 mktemp 建立的暫存目錄且變數有加引號；uninstall 刪除皆為固定路徑，無變數展開風險。
- **systemd unit 強化**：有 NoNewPrivileges、PrivateTmp、ProtectSystem=strict、ProtectHome、PrivateDevices，基本強化到位。
- **架構偵測**：amd64／arm64 判斷與 README v3 日誌宣稱相符。
- **密碼輸入不回顯**：使用 `read -s`，正確（印出問題見第 18 項）。
- **set -e**：三支皆有；install、update 另有 pipefail（uninstall 原版缺 pipefail，修正版已補）。
- **寫死憑證掃描**：除第 3 項的備援預設密碼外，未發現其他寫死的密碼、金鑰或權杖。

---

## README 建議修正清單（不在修正版腳本範圍內，需擁有者處理）

1. 下載網址與專案連結改為 `bruce019/anytls`（第 5 項）。
2. 移除或標明未實作功能：`--menu`、`--tls`、`--update`、`--check-status`、Let's Encrypt、QR Code、連線字串、管理選單、故障排除向導、狀態監控、版本檢查（第 2、15 項）。`--port`、`--password`、`--help` 修正版已實作，可保留。
3. 移除 Alpine 支援宣稱，或實作後再寫回（第 12 項）。
4. 智能端口衝突處理的宣稱改為實際行為：占用時報錯請換埠（第 11 項）。
5. 補上 update 腳本的說明；若改名為 `update_anytls.sh` 一併更新連結（第 17 項）。
6. 註明密碼會出現在程序命令列，多人共用主機的風險（第 10 項）。
7. 加上執行前檢視腳本的提醒與 checksum（第 28 項）。
8. 版本號與腳本統一（第 16 項）。

## 結尾說明

本次檢查為靜態對照，未實際執行任何腳本；`bruce019/anytls` 儲存庫未被修改，未送出任何變更請求（無 commit、無 PR、無 issue）。修正版三支腳本僅供確認，採用與否由擁有者決定；若採用，建議先在測試機驗證安裝、更新、解除安裝完整流程，再同步更新 README（見上方清單）。第 10 項（密碼出現在程序命令列）為腳本層面無法消除的殘餘風險，需上游 anytls-server 支援其他密碼傳遞方式或在 README 明確告知。
