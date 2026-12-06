# X-Sail

**每一节点，皆为航向 · 为跨境而生，为商途导航**

> X-Sail 基于 Xray 核心，专为跨境电商场景深度优化。无论你的店铺在Tiktok、亚马逊还是 Temu，每一个节点都是一条精准的商业航线，助你稳定运营，通达全球。

## 一键安装（含域名与免费证书）

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/install.sh)
```

安装过程会询问**是否使用域名并自动签发 Let's Encrypt 证书**；安装完成后自动开启证书续期（acme.sh cron，续期后自动重启面板）。

## 已装面板，只想补证书

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/cert.sh)
# 或非交互：DOMAIN=panel.example.com bash <(curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/cert.sh)
```

不会改动端口/路径/密码，只申请证书 → 写入面板 → 重启 → 输出 https 地址。

## 连不上？一键诊断

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/diag.sh)
```

检查面板服务、xray 进程与配置、监听端口、防火墙、Reality 伪装目标可达性、出网连通性与错误日志。

## 链接连不上？校验分享链接

```bash
bash <(curl -fsSL "https://raw.githubusercontent.com/tianyou-lab/x-sail-dist/main/checklink.sh?$(date +%s)") "vless://你的链接"
```

逐项比对：网络类型 / 安全类型 / UUID / flow / SNI / shortId / pbk / 域名解析，直接指出哪一项不匹配。

## 换节点端口（高位端口被墙时）

```bash
bash <(curl -fsSL https://cdn.jsdelivr.net/gh/tianyou-lab/x-sail-dist@main/switchport.sh) 443
```

改入站端口 → 放行新端口 → 重启 xray → 输出新的分享链接（uuid/pbk/sid/sni 全部保留）。
可选 `--inbound <ID>` 只改某个入站，`--domain <域名>` 指定链接里的主机名。

## IP 被墙 / 直连不通 → Cloudflare 中转

```bash
bash <(curl -fsSL https://cdn.jsdelivr.net/gh/tianyou-lab/x-sail-dist@main/cdnsetup.sh) cdn.你的域名.com
```

自动创建 VLESS + WebSocket 入站（源站明文 80 端口），并输出 CF 配置步骤与 `wss://` 客户端链接。
客户端只连 Cloudflare 的 443，不依赖服务器 IP 直连。

## 买 VPS 前检测 IP 是否被墙

国内 Windows 上运行（最准）：

```powershell
Invoke-WebRequest https://cdn.jsdelivr.net/gh/tianyou-lab/x-sail-dist@main/testip.ps1 -OutFile testip.ps1
.\testip.ps1 -Ips 1.2.3.4,5.6.7.8
```

判读：全通=可用；ICMP 通但 TCP 全封=被墙（换端口无用）；部分端口不通=端口级封锁。

## 安装内容

- 静态编译的 X-Sail 主程序（`x-sail-linux-amd64`，musl 静态链接，无 glibc 依赖）
- `bin/`：xray 内核 + geoip/geosite 数据
- 自动生成随机端口 / 随机访问路径 / 随机密码
- systemd 服务、防火墙端口放行、日志轮转（logrotate + journald 限额 + 每小时守卫）、BBR
- 可选：Let's Encrypt 证书（acme.sh，80 空闲用 standalone，否则用 443 ALPN）

凭据写入 `/root/x-panel-credentials.txt`。

## 版本记录

| 版本 | 说明 |
|---|---|
| v25.10.13.4 | Release 资产全面更名为 `x-sail-linux-amd64` 与 `x-sail-linux-amd64.tar.gz`，兼容旧版无缝一键升级 |
| v25.10.13.3 | 仓库与更新源全面迁移至 `tianyou-lab/x-sail-dist`；浏览器标签页标题与菜单统一为 `X-Sail` |
| v25.10.13.2 | X-Sail 品牌更新；路由/出站列表多选与全选、路由按入站标签下拉筛选；批量创建新增固定前缀+序号位数；面板自动更新检测推送与一键升级重启；移除 x-ui 菜单广告 |
| v25.10.13.1 | 初始定制版；移除实用导航与 TG 群链接；日志治理；批量生成出站/路由；多防火墙端口放行；交互式域名与证书 |

## 环境变量

`PANEL_PORT` `WEB_PATH` `USERNAME` `PASSWORD` `DOMAIN` `SKIP_CERT=1` `SKIP_HARDEN=1` `SKIP_BBR=1` `GH_TAG`
