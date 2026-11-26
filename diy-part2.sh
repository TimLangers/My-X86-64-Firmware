#!/bin/bash
#
# OpenWrt DIY script part 2 (After Update feeds & .config ready)
#

# 1. 精准修改默认管理 IP
sed -i 's/192.168.1.1/10.1.1.1/g' package/base-files/files/bin/config_generate

# 2. 将中文语言包加入 x86 默认包列表
sed -i 's/DEFAULT_PACKAGES +=/DEFAULT_PACKAGES += luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn luci-i18n-package-manager-zh-cn/g' target/linux/x86/Makefile

# 3. UCI 初始化防线（锁死 IP 与主题）并在首次开机自动安装预埋的 OpenClash 原生 APK
mkdir -p package/base-files/files/etc/uci-defaults
cat << 'EOF' > package/base-files/files/etc/uci-defaults/99-init-settings
#!/bin/sh
uci set network.lan.ipaddr='10.1.1.1'
uci set network.lan.netmask='255.255.255.0'
uci commit network

uci set luci.main.lang=zh_cn
uci set luci.main.mediaurlbase=/luci-static/argon
uci commit luci

if ls /root/luci-app-openclash*.apk >/dev/null 2>&1; then
    apk add --force-overwrite --clean-protected --allow-untrusted /root/luci-app-openclash*.apk && \
        rm -f /root/luci-app-openclash*.apk
fi

rm -f /var/run/fw4.lock /var/run/luci-reload.lock
exit 0
EOF
chmod +x package/base-files/files/etc/uci-defaults/99-init-settings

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

# 6. 确保 .config 中 dnsmasq 切为 dnsmasq-full，并启用 PassWall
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
EOF
fi

# 7. 固化 J1900 功耗补丁（防止低功耗 C-States 深睡导致死机）
echo "🛠️ 正在源头固化 J1900 修复参数 (intel_idle.max_cstate=1) ..."
find target/linux/x86/ -name "config-*" | while read -r config_file; do
    if grep -q "CONFIG_CMDLINE=" "$config_file"; then
        sed -i 's/CONFIG_CMDLINE="/&intel_idle.max_cstate=1 /' "$config_file"
    else
        echo 'CONFIG_CMDLINE="intel_idle.max_cstate=1"' >> "$config_file"
    fi
done

GRUB_TEMPLATE="target/linux/x86/image/grub.cfg"
if [ -f "$GRUB_TEMPLATE" ]; then
    sed -i 's/noinitrd/noinitrd intel_idle.max_cstate=1/g' "$GRUB_TEMPLATE"
    echo "✅ GRUB 模板注入参数成功"
fi

echo "✅ diy-part2.sh 执行完毕。"
