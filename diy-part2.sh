#!/bin/bash
#
# OpenWrt DIY script part 2 (After Update feeds & .config ready)
#

# 1. 精准修改默认管理 IP
sed -i 's/192.168.1.1/10.1.1.1/g' package/base-files/files/bin/config_generate

# 2. 将中文语言包加入 x86 默认包列表
sed -i 's/DEFAULT_PACKAGES +=/DEFAULT_PACKAGES += luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn luci-i18n-package-manager-zh-cn/g' target/linux/x86/Makefile

# 3. UCI 初始化防线（锁死 IP 与主题）
mkdir -p package/base-files/files/etc/uci-defaults
cat << 'EOF' > package/base-files/files/etc/uci-defaults/99-init-settings
#!/bin/sh
uci set network.lan.ipaddr='10.1.1.1'
uci set network.lan.netmask='255.255.255.0'
uci commit network

uci set luci.main.lang=zh_cn
uci set luci.main.mediaurlbase=/luci-static/argon
uci commit luci

rm -f /var/run/fw4.lock /var/run/luci-reload.lock
exit 0
EOF
chmod +x package/base-files/files/etc/uci-defaults/99-init-settings

# 3.1 首次开机安装预埋的 OpenClash 原生 APK
#     成功返回 0（脚本被删除）；失败返回 1（脚本保留，下次开机重试）
cat << 'EOF' > package/base-files/files/etc/uci-defaults/98-install-openclash
#!/bin/sh
ls /root/luci-app-openclash*.apk >/dev/null 2>&1 || exit 0
if apk add -q --force-overwrite --clean-protected --allow-untrusted /root/luci-app-openclash*.apk; then
    rm -f /root/luci-app-openclash*.apk
    exit 0
fi
exit 1
EOF
chmod +x package/base-files/files/etc/uci-defaults/98-install-openclash

# 4. 剔除可能导致编译冲突的包
[ -d "feeds/packages/net/onionshare-cli" ] && rm -rf feeds/packages/net/onionshare-cli

# 5. 预埋编译期下载：抓取 OpenClash 官方最新原生 .apk 包放入 /root
echo "📥 正在编译期在线抓取 OpenClash 官方最新原生 .apk 包..."
mkdir -p package/base-files/files/root

CURL_AUTH=()
if [ -n "$GITHUB_TOKEN" ]; then
    CURL_AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi

curl -fsSL --retry 3 "${CURL_AUTH[@]}" https://api.github.com/repos/vernesong/OpenClash/releases/latest -o /tmp/oc_version || true

if [ -s "/tmp/oc_version" ]; then
    download_url=$(grep -o '"browser_download_url": *"[^"]*\.apk"' /tmp/oc_version | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/')
    if [ -n "$download_url" ]; then
        file_name=$(basename "$download_url")
        if curl -fL --retry 3 "${CURL_AUTH[@]}" "$download_url" -o "package/base-files/files/root/$file_name"; then
            echo "✅ OpenClash 原生包 [$file_name] 成功打包进固件预装区"
        else
            echo "⚠️ OpenClash .apk 下载失败，跳过预埋"
            rm -f "package/base-files/files/root/$file_name"
        fi
    else
        echo "⚠️ 未能解析到最新的 .apk 下载链接"
    fi
else
    echo "⚠️ 获取 OpenClash 版本号超时或失败"
fi

# 6. 确保 .config 中 dnsmasq 切为 dnsmasq-full，并启用 PassWall / Argon / OpenClash 依赖
if [ -f ".config" ]; then
    sed -i '/CONFIG_PACKAGE_dnsmasq[=_]/d' .config
    sed -i '/# CONFIG_PACKAGE_dnsmasq is not set/d' .config
    echo '# CONFIG_PACKAGE_dnsmasq is not set' >> .config

    cat << 'EOF' >> .config
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_dnsmasq_full_dhcp=y
CONFIG_PACKAGE_dnsmasq_full_dhcpv6=y
CONFIG_PACKAGE_dnsmasq_full_nftset=y
CONFIG_PACKAGE_luci-app-passwall=y
CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y
CONFIG_PACKAGE_xray-core=y
CONFIG_PACKAGE_sing-box=y
CONFIG_PACKAGE_chinadns-ng=y
CONFIG_PACKAGE_dns2socks=y
CONFIG_PACKAGE_ipt2socks=y
CONFIG_PACKAGE_microsocks=y
CONFIG_PACKAGE_tcping=y
CONFIG_PACKAGE_v2ray-geodata=y
CONFIG_PACKAGE_geoview=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_luci-app-argon-config=y
CONFIG_PACKAGE_bash=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_ip-full=y
CONFIG_PACKAGE_ruby=y
CONFIG_PACKAGE_ruby-yaml=y
CONFIG_PACKAGE_unzip=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_kmod-inet-diag=y
CONFIG_PACKAGE_kmod-nft-tproxy=y
CONFIG_PACKAGE_luci-compat=y
EOF
fi

# 7. 固化 J1900 功耗补丁（防止低功耗 C-States 深睡导致死机）
echo "🛠️ 正在源头固化 J1900 修复参数 (intel_idle.max_cstate=1) ..."

# 7.1 内核内置 cmdline（需要 CMDLINE_BOOL=y 才会生效），仅改 x86/64 一处避免重复
KCFG="target/linux/x86/64/config-default"
if [ -f "$KCFG" ]; then
    sed -i '/^CONFIG_CMDLINE_BOOL=/d;/^# CONFIG_CMDLINE_BOOL is not set/d;/^CONFIG_CMDLINE=/d;/^# CONFIG_CMDLINE is not set/d' "$KCFG"
    printf '%s\n' 'CONFIG_CMDLINE_BOOL=y' 'CONFIG_CMDLINE="intel_idle.max_cstate=1"' >> "$KCFG"
    echo "✅ 内核内置 cmdline 注入成功: $KCFG"
else
    echo "⚠️ 未找到 $KCFG，跳过内核内置 cmdline"
fi

# 7.2 GRUB 模板（遍历 grub*.cfg，在 @CMDLINE@ 占位符后追加参数）
patched=0
for f in target/linux/x86/image/grub*.cfg; do
    [ -f "$f" ] || continue
    if grep -q '@CMDLINE@' "$f" && ! grep -q 'intel_idle.max_cstate=1' "$f"; then
        sed -i 's/@CMDLINE@/@CMDLINE@ intel_idle.max_cstate=1/' "$f"
        echo "✅ GRUB 模板注入参数成功: $f"
        patched=1
    fi
done
[ "$patched" = 1 ] || echo "⚠️ 未找到可注入的 GRUB 模板，仅依赖内核内置 cmdline"

echo "✅ diy-part2.sh 执行完毕。"
