# Glossa 自动安装与配置指南（面向 AI Agent）

本文档供用户的 AI Agent（如 Claude Code、Codex、Cursor、Antigravity 等）读取执行，用于自动完成 Glossa macOS 客户端的安装、校验与可选离线词典配置。

## 安全与权限边界（必须遵守）

1. **禁止索取或经手 API Key**：不要向用户索要任何大模型或 TTS 的 API Key，也不要读取用户环境变量里的密钥写入 Glossa 配置。AI 模型配置由用户在应用「设置 → AI 模型」中自行粘贴。
2. **禁止绕过系统权限控制**：macOS「辅助功能」权限必须由用户亲手在系统设置中开启。只能使用 `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"` 唤起设置页并提示用户操作。
3. **只安装官方 Release 产物**：仅从 `https://github.com/DGU-stallion/glossa/releases` 下载安装包，优先使用 `.dmg`，其次 `.zip`。

## 步骤

### 1. 检查运行环境

```bash
sw_vers -productVersion   # 要求 macOS >= 14.4
uname -m                  # arm64 或 x86_64
```

若系统低于 `14.4`，立即停止并告知用户不支持。

### 2. 下载并安装最新 Release（DMG）

```bash
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 优先使用 gh CLI；若未安装或未登录，改用 GitHub Releases 最新链接配合 curl。
if command -v gh >/dev/null 2>&1; then
  gh release download --repo DGU-stallion/glossa --pattern 'Glossa-v*-macos.dmg' --dir "$TMP_DIR"
else
  DMG_URL="$(curl -fsSL https://api.github.com/repos/DGU-stallion/glossa/releases/latest | python3 -c 'import sys,json; assets=json.load(sys.stdin)["assets"]; print(next(a["browser_download_url"] for a in assets if a["name"].endswith(".dmg")))')"
  curl -fL "$DMG_URL" -o "$TMP_DIR/Glossa-macos.dmg"
fi

DMG_FILE="$(ls "$TMP_DIR"/*.dmg | head -n 1)"
MNT_DIR="$TMP_DIR/mnt"
mkdir -p "$MNT_DIR"

# 若旧版正在运行，先退出后再覆盖。
pkill -x Glossa 2>/dev/null || true
sleep 0.3

hdiutil attach -readonly -nobrowse -mountpoint "$MNT_DIR" "$DMG_FILE"
rm -rf /Applications/Glossa.app
ditto "$MNT_DIR/Glossa.app" /Applications/Glossa.app
hdiutil detach "$MNT_DIR"

# Glossa 为本地 ad-hoc 签名（未公证），清除下载隔离属性以避免“已损坏/无法打开”弹窗。
xattr -cr /Applications/Glossa.app
```

验证安装：

```bash
codesign --verify --deep --strict /Applications/Glossa.app && echo "SIGN_OK"
```

### 3. （可选）导入 ECDICT 离线词典

向用户确认是否需要下载并导入约 43 MB 的本地 ECDICT 词典（不导入也可运行，但会回落系统词典，考纲标签与排版效果不如 ECDICT）。用户确认后执行：

```bash
DICT_SCRIPT="$TMP_DIR/import_ecdict.py"
curl -fsSL https://raw.githubusercontent.com/DGU-stallion/glossa/main/apps/macos/scripts/import_ecdict.py -o "$DICT_SCRIPT"
python3 "$DICT_SCRIPT"
```

导入目标路径为 `~/Library/Application Support/Glossa/vocab_dict.sqlite`。

### 4. 启动应用并打开辅助功能设置页

```bash
open /Applications/Glossa.app
sleep 0.8
pgrep -x Glossa && echo "RUNNING"
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
```

### 5. 汇报给用户的收尾清单

安装完成后，简明提醒用户完成以下 3 项手动操作：
1. 在刚刚打开的 **系统设置 → 隐私与安全性 → 辅助功能** 中开启 `Glossa`（若是覆盖升级后开关已开但仍提示未授权，先选中 `Glossa` 点 `-` 移除，再点 `+` 重新添加 `/Applications/Glossa.app`）。
2. 在任意应用选中英文，按默认快捷键 **`⌥ D`** 测试查词/翻译；按 **`Tab`** 可展开长难句拆解（如需修改快捷键，点击顶部菜单栏图标 → `设置...`）。
3. （可选）如需启用长难句 AI 拆解或 Gemini TTS 朗读，自行在「设置 → AI 模型」中填写接口地址、模型名与 API Key，并点击「测试联通」。
