# CI/CD 安全契約

## 憑證與信任邊界

- `GITHUB_TOKEN` 預設僅 `contents: read`；私有 npm 讀取、SARIF、Firebase PR checks、release/publish 由對應 workflow 明訂額外權限。呼叫端不得授予低於被呼叫 workflow 所需的權限。
- 明列必要 secrets，不使用 `secrets: inherit`。Slack webhook 優先從同名 secrets 取得，舊 vars 僅供遷移相容；新增設定一律使用 secrets。
- GitHub App 套件認證使用固定版本，透過 job 環境設定 Git URL rewrite，避免寫入工作目錄或 `~/.gitconfig`。npmrc 只寫 `${NODE_AUTH_TOKEN}` 字面值。
- 下載私有依賴後清理 job 與當前 shell 的 Git/npm 認證，才執行 build/test。Go 的編譯與 Docker 發布使用不同 runner；編譯 runner 不注入 GCP 金鑰。其他建置暫以延後 GCP 認證降低暴露範圍。
- 這些清理用來防止意外繼承，**不是同一 runner 內惡意程式碼的安全隔離**；套件安裝 hook、前步驟暫存檔及背景程序仍有風險。私有依賴 App 應限制為必要 repository 的唯讀權限；外部 PR 不得取得 App/GCP secret。Go 編譯仍能接觸私有依賴認證；高信任需求應進一步把下載、無金鑰建置、發布分開 runner，並以受限 OIDC 取代長效 GCP JSON key。

## Shell、建置與發布

- GitHub expression 只透過 `env` 傳入 shell，不能直接內插 `run`。外部文字須當作資料處理；通知以 `jq` 編碼 JSON，不以固定 EOF 寫入環境檔。
- 第三方 actions 固定完整 commit SHA，更新須審查 SHA 與原始碼；遠端 helper 腳本也固定 commit，不能下載 mutable `main` 後執行。固定 npm 頂層版本仍不等於鎖定完整間接依賴。
- Docker 必須在根 `.dockerignore` 與已存在的 Dockerfile-specific ignore 最後排除 `.git`、`.npmrc`、`.netrc`、`gha-creds-*.json`、`sa.json`、`ssl.key`，避免後面的 `!` 規則重新包含。不得把 secret 放進 build args、image labels、artifact 或 cache。
- GCS 僅同步 `NODE_BUILD_PATH` 指向的產物子目錄，禁止專案根目錄；另外排除認證檔與 `.env*`。呼叫端須確認產物目錄沒有編入 runtime secrets。
- HTTP Cloud Run 使用本次 `github.sha` 的 image tag。tag 仍可被覆寫；若需要不可變的發布證明，應另採 registry digest 與受保護 artifact provenance。
- 工具庫不會替使用端自動建立測試相依、部署 concurrency、分支保護或 code review 閘門；這些屬於呼叫端政策。通用掃描的 Trivy 與 npm audit 會依門檻回報失敗，SARIF/JSON 保留供修正問題。HTTP 服務公開存取與 ingress 行為維持相容，IAM 與應用程式授權仍須另行驗證。
- Go runner 間僅傳遞一個 binary，artifact 保留一天、每次產生獨立名稱，下載限定 producer 回傳的 artifact ID。發布前核對單一 regular file、SHA-256 與工作目錄範圍，拒絕 symlink／路徑穿越並恢復 `0755`。校驗碼只保證內容一致，不證明 binary 沒有惡意行為；產物過期後須重跑建置。

## 驗證

在本專案根目錄，使用可拋棄 venv 安裝 `PyYAML==6.0.3`，並準備 `jq`：

```sh
python -m unittest discover -s tests -v
actionlint -shellcheck='' .github/workflows/*.yaml
gitleaks dir . --redact=100 --no-banner
```

`testing.workflows.v1.yaml` 在 PR/push 執行固定版本的 actionlint、離線假資料回歸與目前檔案金鑰掃描。假命令測試不會登入、通知、push 或部署，不能代替真實 GitHub runner、Docker image 或 GCP IAM 驗收。Gitleaks 偵測結果需人工分類；零命中不代表絕無金鑰。

## 上線順序與必要收尾

1. 在管理端撤銷並輪替所有曾提交或輸出過的 PAT、Google Chat/Slack webhook、Twilio token；刪除目前檔案內容無法撤銷舊憑證。不要把金鑰值寫進 issue、PR、日誌或掃描報告。
2. 把 `lc-superstar/.github/config/{dev,prod}.yaml` 的 webhook 移入既有機密管理流程；先建立並驗證替代設定，不能以猜測的 Secret Manager 路徑替換。
3. 本輪僅修改 `util_scripts`；保留 `lc-superstar` 既有工作樹。先發布工具庫變更，既有 `@main` 呼叫即可取得相容修補，不要求使用端改 YAML。`util_scripts` 是 `lc-superstar` 目前使用的工具庫；修改 `util_actions` 不會自動影響它。`util_actions` 內部 composite 與呼叫端暫時仍引用 `@main`，須在修補已發布後固定到**包含修補**的完整 SHA，不能固定到尚未修補的舊 SHA。
4. GitHub 規則集須涵蓋實際 dev/prod 分支，要求品質檢查與 CI 設定 code review；不得僅依本機 workflow 判定遠端政策已生效。
5. 在 GitHub 實跑受控 dev 流程，檢查產出 image/registry、遮罩日誌、部署 revision 與通知；確認無認證檔後再推進正式環境。既有 scan finding 若導致 gate 失敗，應修正 finding，不應恢復忽略錯誤。


## 共用 action 接線

官方 App 認證、清理、binary artifact、Docker、HTTP/GCS 部署與 release helper 已整理到 util_actions；util_scripts 保留舊 workflow 路徑作相容入口。詳見 [模組遷移契約](../util_actions/docs/module-migration.md)。單獨 checkout 時可在 util_actions repository 的 docs/module-migration.md 查閱同一文件。

目前設定使用待發布的 util_actions@main 參照。必須先發布 util_actions，再將參照固定到包含模組的完整 SHA，最後發布 util_scripts；這些路徑尚未在線上驗收。

既有 GH_APP_CREDENTIALS_TOKEN 不需改名。新設定可用 GH_APP_PRIVATE_KEY secret 加 CI_GH_APP_CLIENT_ID variable；extra org 由 CI_GH_APP_EXTRA_ORG 明確 opt-in。Packages 另用 GH_PACKAGES_TOKEN（必要時）或 GITHUB_TOKEN，不借用 App token。

Go 已分離編譯／發布 runner；Node/Python 的 runner 分離、Go per-architecture binary、Proto 完整遷移與 Canary 自動健康／回退仍待完成。OIDC 模組及 digest／依賴限制是可選能力，不能視為使用端及管理端設定已啟用。

## OCI 封裝與發布隔離

Go 的 amd64／arm64 native build、Dockerfile package、credentialed publish 分開 runner；Node／Nuxt／Python 保留 build＋package context，另以 fresh publish runner 還原固定 artifact ID 與 SHA，驗證後才登入及推送。publish 不 checkout／執行專案程式。新增 helper 須先發布 util_actions，再固定其真實 SHA；目前 @main 是待發布接線。原有 workflow inputs／image_digest output 保留，回退以工具庫已驗證版本為單位，不改使用端。詳細設計與限制見 util_actions 的 docs/isolated-builds.md。

## 診斷與發布收據

四個 build 入口新增 optional DIAGNOSTICS=false、PUBLISH_RECEIPT=true。收據只記錄來源、image digest、tag 進度及固定錯誤碼，保留一天；保存失敗只警告，不掩蓋 registry 發布結果。receipt_artifact_id／receipt_sha256 為新增 outputs，舊 image_digest 合約保留。元件層 resume 必須匹配原 archive／source／run，先重查已嘗試的 tags；wrapper 不自動下載或重試。詳見 util_actions/docs/publication-receipts.md。

## 模組化影像驗證

新增 testing.image.v1.yaml 相容入口，組合固定 artifact ID／SHA 還原與離線 validate-oci；無需雲端認證。四個 build 入口新增 image_artifact_id 與 image_artifact_sha256 outputs，可交給後續驗證使用。舊 image_digest 不變；payload archive SHA 與 image digest 不可混用。共用 runtime 僅位於 util_actions 同一 action checkout，不依賴使用端或本庫。詳見 util_actions/docs/modular-runtime.md。

## 純 Shell 工具層

所有客製 action helpers、Canary 邏輯、metadata generator、參照檢查與 regression 已改為 Bash，CI 不建立 Python virtualenv。驗證入口為 `bash tests/shell/run.sh`，共用實作由 util_actions 同一 checkout 提供。`build.python` 保留應用程式的 Python 建置功能；不會為工具操作執行客製 Python helper。舊 Python 測試數僅為歷史紀錄，現行證據以 shell／Docker fixture 實跑為準。
