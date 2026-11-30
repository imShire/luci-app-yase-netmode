# luci-app-yase-netmode

有线宽带（wan）与 5G 蜂窝（usbwan）双链路的出口模式切换插件，fork 自
[FAN789/luci-app-h5000m-netmode](https://github.com/FAN789/luci-app-h5000m-netmode)
（Apache-2.0），针对 JDCloud RE-SS-01（ImmortalWrt, qualcommax/ipq60xx）适配。

## 功能

- 四种出口策略：有线 WAN 优先（`wan_first`）、5G 优先（`modem_first`）、
  仅有线（`wan_only`）、仅 5G（`modem_only`）
- 卡片式 LuCI 界面（网络 → 网络模式），5 秒轮询当前出口与链路状态
- 接口 hotplug 自动重算，链路恢复后无需人工干预
- procd 常驻公网健康检查：每 5 秒一轮，绑定各自网卡探测 `223.5.5.5` 与
  `119.29.29.29`，两个地址都成功才算该线路可用
- 连续 10 轮失败后将故障 IPv4 默认路由降到离线 metric，备用线路自动接管；
  连续 10 轮全部成功后恢复原 metric，自动切回首选线路
- 仅公网默认路由参与健康切换；访问内网的静态路由始终保留原出口
- DHCP 续约后自动协调路由；接口仍 up、但默认路由被静态路由覆盖或意外删除时，
  根据 netifd 保存的地址和网关重建直连及默认路由
- IPv6 自动跟随 IPv4 出口（避免 IPv4 走 WAN、IPv6 走 5G 的分流），并避免
  DHCPv6 失败事件形成反复重启循环
- 默认出口变化时自动重载代理服务（内置 daed，额外服务用
  `list proxy_services` 配置）
- UCI 持久化 `/etc/config/yase_netmode`，sysupgrade 保留
- 不依赖 mwan3、不依赖云服务、不收集任何数据

## 与原插件的区别

| 项目 | h5000m-netmode | yase-netmode |
|---|---|---|
| 5G 接口 | 扫描 MT5700M/USB section | 固定 `usbwan`，IPv6 探测 `usbwan6`/`@usbwan` |
| 代理联动 | 仅硬编码 daed | daed + 可配置 `proxy_services` 列表 |
| ACL | 可写 network/mt5700m | 只写 yase_netmode |
| 菜单 | 网络 → Mobile Network | 网络 → 网络模式 |

## 安装

本项目针对使用 `apk` 的 ImmortalWrt 构建真实 APK。推荐通过 GitHub Actions 的
`Build Release` workflow 构建，不要使用旧的本地 `build-ipk.sh`。

```sh
# 上传 GitHub 后，打 tag（tag 必须和 Makefile 的 PKG_VERSION 一致）
git tag v1.2.0
git push origin v1.2.0
```

Actions 完成后会生成两个包：

```text
luci-app-yase-netmode-1.2.0-r1.apk
luci-i18n-yase-netmode-zh-cn-*.apk
```

在路由器上安装（包由你自己的 GitHub Actions 构建）：

```sh
apk add --allow-untrusted /tmp/luci-app-yase-netmode-1.2.0-r1.apk
apk add --allow-untrusted /tmp/luci-i18n-yase-netmode-*.apk
```

如果以后把包发布到自己的 APK 仓库，应使用仓库签名公钥安装，而不是长期使用
`--allow-untrusted`。安装完成后强制刷新 LuCI（Ctrl+F5）。

## 健康检查配置

默认值位于 `/etc/config/yase_netmode`：

```sh
option health_enabled '1'
option health_interval '5'
option health_timeout '2'
option health_failures '10'
option health_recoveries '10'
list health_targets '223.5.5.5'
list health_targets '119.29.29.29'
```

`health_targets` 中的地址必须全部 ping 通才算成功。修改后执行
`/etc/init.d/yase-netmode restart` 使监控重新读取配置。关闭健康检查不会关闭
DHCP 续约后的缺失路由修复。

## 本地静态检查

```sh
sh -n root/etc/hotplug.d/iface/95-yase-netmode
sh -n root/etc/udhcpc.user.d/95-yase-netmode
sh -n root/etc/init.d/yase-netmode
sh -n root/etc/uci-defaults/90-yase-netmode
sh -n root/usr/sbin/yase-netmode
node --check htdocs/luci-static/resources/view/yase_netmode/netmode.js
bash tests/health-check.sh
```

## 注意

- 健康检查仅用于 IPv4 出口切换，不会把故障接口 `ifdown`；接口地址和联网路由
  保留，以便继续探测恢复。仅在 `wan_first` / `modem_first` 两种模式启用。
- 内网静态路由不参与切换。不要为 WAN 自身直连网段再配置同前缀的
  `via <WAN 网关>` 静态路由，例如 WAN 为 `192.168.6.212/24` 时，不应配置
  `192.168.6.0/24 via 192.168.6.250`；该条目会覆盖直连路由。
- 两个探测地址是“与”关系：任意一个不通就计为该轮失败。上级网络若屏蔽 ICMP，
  也会被判定为故障。阈值、间隔和地址可在 `/etc/config/yase_netmode` 调整。
- 故障切换时已有 TCP 连接会因源地址变化而断开（属自动恢复，非完全无缝）。
- 构建脚本使用 ImmortalWrt `qualcommax/ipq60xx` snapshot SDK，并通过 SDK 生成 APK。
- 目标固件版本如不是当前 snapshot，建议把 `IMMORTALWRT_SDK_BASE_URL` 指向完全匹配的 SDK 目录。
