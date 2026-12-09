# X-Sail

**每个节点，皆为航向 · 为跨境而生，为商途导航**

> X-Sail 基于 Xray 核心（v3 架构深度定制），专为跨境电商与多节点运维场景优化。无论你的店铺在 TikTok、亚马逊还是 Temu，每一个节点都是一条精准的商业航线，助你稳定运营，通达全球。

---

## 界面预览

### 1. 系统状态总览（毛玻璃极光仪表盘）
实时监控 CPU / 内存 / 交换空间 / 存储圆环、实时网速、总流量与 TCP/UDP 连接数，集成 Xray 服务启停、版本切换、日志、备份恢复与快捷测速入口。

![系统状态总览](docs/screenshots/01-overview.png)

### 2. 入站列表与展开客户端子表
支持在入站行直接点击 `+` 展开客户端子表，快速完成二维码查看、编辑、重置流量、删除与分组标识；入站行 `⋮` 菜单内置添加客户端、批量创建（支持 **固定前缀 + 起始序号 + 序号位数补零**）、重置流量及清理耗尽客户端。

![入站列表与展开客户端](docs/screenshots/02-inbounds-clients.png)

### 3. 11 种协议一键配置 + 端口与防火墙自动放行
内置 11 种生产级协议预设，自动避开已占用端口并按协议标注 `TCP` / `UDP` / `TCP+UDP`；实时检测本机端口占用与防火墙状态（`ufw` / `firewalld` / `iptables`），默认创建时自动放行对应端口并在结果页提示云厂商安全组放行端口。

![入站一键配置与防火墙检测](docs/screenshots/03-one-click-setup.png)

### 4. Xray 路由规则与出站规则管理
支持路由规则复选框多选、全选、批量删除及按「入站标签」下拉分组筛选；内置一键国内直连 + 屏蔽广告/BT、一键 AI/流媒体分流、一键 WARP / IPv4 / 黑洞出站，以及粘贴代理列表批量生成出站与路由。

![Xray 路由规则](docs/screenshots/04-xray-routing.png)

### 5. 多机器统一管理（节点 · 主机 · 分组）
将多台服务器集中管理（节点）、中转 / CDN 订阅地址覆写（主机）与客户分级及专属线路绑定（分组）整合在统一视图中，并内置清晰的联动使用指引。

![多机器统一管理](docs/screenshots/05-multi-server.png)

### 6. 全中文内置 API 文档与 WebSocket 事件
零外链依赖，内置完整中文版 `X-Sail Panel API`（OpenAPI 3.0，含 15 个分组与 250 个接口）与 `WebSocket 事件` 实时推送文档，支持面板内直接在线调试。

![中文内置 API 文档](docs/screenshots/06-api-docs.png)

---

## 核心功能一览

- **极光毛玻璃 UI 与扁平导航**：经典四项顶栏导航（`系统状态`、`入站列表`、`面板设置`、`Xray 配置`），支持浅色 / 深色 / 极夜主题切换；内置防浏览器自动翻译 DOM 崩溃保护。
- **11 种协议一键配置 + 自动放行端口**：自动生成随机端口、UUID、REALITY/X25519/ML-KEM-768 密钥，自动探测端口占用并按 `TCP` / `UDP` / `TCP+UDP` 自动放行本机防火墙（兼容 `systemd ProtectSystem=full` 沙箱）。
- **高效的客户端与批量运维**：入站行内展开客户端子表；批量创建支持 `固定前缀 + 起始序号 + 序号位数`（自动补零，如 `us01`、`us02`）并实时预览名称。
- **Xray 分流与批量出站**：基础配置采用手风琴折叠布局（含基本路由）；路由规则与出站规则均支持多选、全选、批量删除；支持粘贴多行代理列表一键批量生成出站与对应路由规则；一键 WARP / IPv4 / 黑洞按钮均带悬浮功能说明。
- **多机器统一管理**：主控一键接入多台 X-Sail 子节点，统一查看状态、跨节点部署入站、合并多地区订阅，并通过「主机」覆写中转/CDN 地址、「分组」为不同客户群下发专属线路。
- **默认安全加固**：全新安装自动生成随机端口、随机访问路径、随机密码，以及 **16 位随机字母+数字订阅路径**（`subPath` / `subJsonPath` / `subClashPath`），杜绝默认 `/sub/` 暴露。
- **在线版本检测与一键升级**：面板顶部版本号弹窗及命令行 `x-sail update`（兼容 `x-ui update`）均直连 `tianyou-lab/x-sail-dist`，自动校验 SHA256 并在迁移失败时回滚旧二进制，升级不丢失数据库与配置。

### 一键配置内置协议清单

| 预设协议组合 | 传输层 | 域名 / 证书 | 适用场景 |
| --- | :---: | :---: | --- |
| VLESS + TCP + REALITY (`xtls-rprx-vision`) | TCP | 免域名证书 | 直连主力首选，抗主动探测 |
| VLESS + XHTTP + REALITY | TCP | 免域名证书 | 抗阻断新传输 |
| VLESS + XHTTP + 后量子加密 (`ML-KEM-768`) | TCP | 免域名证书 | 免域名抗量子直连 |
| VLESS + WebSocket + TLS | TCP | 需要 | 适合套 Cloudflare CDN |
| Shadowsocks 2022 (`AES-256-GCM`) | TCP+UDP | 免域名证书 | 低延迟省 CPU，适合中转 / 落地 |
| Hysteria2 (`QUIC + TLS`) | UDP | 需要 | 高丢包 / 跨境长肥管道最强 |
| TUIC v5 (`QUIC + 0-RTT`) | UDP | 需要 | 多路复用低延迟 |
| Trojan + TLS | TCP | 需要 | 有真域名证书时稳定兼容 |
| WireGuard | UDP | 免域名证书 | 纯内网 / 自建设备互联 |
| AmneziaWG | UDP | 免域名证书 | 自用组网 + DPI 混淆 |
| MTProto (`FakeTLS`) | TCP | 免域名证书 | 专供 Telegram 代理 |

---

## 一键安装与升级

### 全新安装（含域名与免费证书）

```bash
(command -v curl >/dev/null || { command -v apt-get >/dev/null && apt-get update && apt-get install -y curl ca-certificates; } || { command -v dnf >/dev/null && dnf install -y curl ca-certificates; } || { command -v yum >/dev/null && yum install -y curl ca-certificates; } || { command -v apk >/dev/null && apk add --no-cache curl bash ca-certificates; } || { command -v pacman >/dev/null && pacman -Sy --noconfirm curl ca-certificates; } || { command -v zypper >/dev/null && zypper install -y curl ca-certificates; }) && curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/install.sh -o /tmp/xsail-install.sh && bash /tmp/xsail-install.sh && rm -f /tmp/xsail-install.sh
```

> 说明：精简系统（如 RackNerd 最小化 Debian/Ubuntu/CentOS/Alpine 镜像）若未预装 `curl`，上述命令会自动安装 `curl` 与 `ca-certificates` 后再启动安装脚本。

安装过程会询问**是否使用域名并自动签发 Let's Encrypt 证书**；安装完成后自动开启证书续期（acme.sh cron，续期后自动重启面板），并自动随机化访问路径与订阅路径。

### 一键升级到最新版（保留全部数据）

可直接在面板右上角点击版本号执行 **「更新面板」**，或在服务器终端执行：

```bash
(command -v curl >/dev/null || { command -v apt-get >/dev/null && apt-get update && apt-get install -y curl ca-certificates; } || { command -v dnf >/dev/null && dnf install -y curl ca-certificates; } || { command -v yum >/dev/null && yum install -y curl ca-certificates; } || { command -v apk >/dev/null && apk add --no-cache curl bash ca-certificates; } || { command -v pacman >/dev/null && pacman -Sy --noconfirm curl ca-certificates; } || { command -v zypper >/dev/null && zypper install -y curl ca-certificates; }) && curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/update.sh -o /tmp/xsail-update.sh && bash /tmp/xsail-update.sh && rm -f /tmp/xsail-update.sh
```

如需指定升级到某个版本标签（例如 `v3.12.0`）：

```bash
(command -v curl >/dev/null || { command -v apt-get >/dev/null && apt-get update && apt-get install -y curl ca-certificates; } || { command -v dnf >/dev/null && dnf install -y curl ca-certificates; } || { command -v yum >/dev/null && yum install -y curl ca-certificates; } || { command -v apk >/dev/null && apk add --no-cache curl bash ca-certificates; } || { command -v pacman >/dev/null && pacman -Sy --noconfirm curl ca-certificates; } || { command -v zypper >/dev/null && zypper install -y curl ca-certificates; }) && curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/update.sh -o /tmp/xsail-update.sh && XUI_UPDATE_TAG="v3.12.0" bash /tmp/xsail-update.sh && rm -f /tmp/xsail-update.sh
```

---

## 实用工具

### 买 VPS 前检测 IP 是否被墙

国内 Windows 上运行（最准）：

```powershell
Invoke-WebRequest https://cdn.jsdelivr.net/gh/tianyou-lab/x-sail-dist@main/testip.ps1 -OutFile testip.ps1
.\testip.ps1 -Ips 1.2.3.4,5.6.7.8
```

判读：全通=可用；ICMP 通但 TCP 全封=被墙（换端口无用）；部分端口不通=端口级封锁。

---

## 安装内容

- X-Sail 主程序（`X-Sail-v<ver>-linux-<arch>.tar.gz`，附带 `.sha256` 校验文件）
- `bin/`：Xray 内核 + MTProto sidecar + geoip / geosite 路由数据
- `ops/`：自动化部署、证书续期、日志守护与更新脚本
- 自动生成随机端口 / 随机访问路径 / 随机订阅路径 / 随机密码
- systemd 沙箱安全服务、防火墙端口放行、日志轮转（logrotate + journald 限额 + 每小时守卫）、BBR
- 可选：Let's Encrypt 证书（acme.sh，80 空闲用 standalone，否则用 443 ALPN）

---

## 版本记录

| 版本 | 说明 |
| --- | --- |
| **v3.12.0** | 初始版本：极光毛玻璃总览与扁平四项侧栏；11 种协议一键配置 + 端口占用检测与本机防火墙（`ufw`/`firewalld`/`iptables`）按 TCP/UDP 自动放行；入站展开客户端子表与固定前缀+序号位数批量创建；Xray 折叠式基础配置、路由/出站全选批量删除、一键分流预设与粘贴代理批量生成；整合「多机器统一管理」（节点/主机/分组）并内置指引；安装自动随机化订阅路径；全中文内置 `X-Sail Panel API` 与 `WebSocket 事件` 文档；面板与 CLI 全面切换至 `tianyou-lab/x-sail-dist` 更新源并新增 `update.sh` |

## 环境变量

`PANEL_PORT` `WEB_PATH` `USERNAME` `PASSWORD` `DOMAIN` `SKIP_CERT=1` `SKIP_HARDEN=1` `SKIP_BBR=1` `GH_TAG` `XUI_UPDATE_TAG` `XUI_SUB_PATH`
