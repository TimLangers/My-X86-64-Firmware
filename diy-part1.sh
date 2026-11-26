#!/bin/bash
#
# OpenWrt DIY script part 1 (Before Update feeds)
#

# 清理旧源可能存在的脏数据（防止重名包冲突）
sed -i '/argonconfig/d' feeds.conf.default
sed -i '/openclash/d' feeds.conf.default
sed -i '/argon/d' feeds.conf.default
sed -i '/passwall/d' feeds.conf.default

# 注入 PassWall 软件源（与 workflow 幂等去重）
grep -q "openwrt-passwall-packages" feeds.conf.default || \
    sed -i '1i src-git passwall_luci https://github.com/Openwrt-Passwall/openwrt-passwall.git;main\nsrc-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main' feeds.conf.default

# 1. 建立自定义本地包存放目录
mkdir -p package/custom

# 2. OpenClash 改由 diy-part2.sh 下载原生 .apk 预埋进固件首启安装

# 3. 拉取 Argon 主题及配置后台
if [ ! -d "package/custom/luci-theme-argon" ]; then
    git clone --depth 1 https://github.com/jerrykuku/luci-theme-argon.git package/custom/luci-theme-argon
    echo "✅ Argon 主题克隆成功"
fi

if [ ! -d "package/custom/luci-app-argon-config" ]; then
    git clone --depth 1 https://github.com/jerrykuku/luci-app-argon-config.git package/custom/luci-app-argon-config
    echo "✅ Argon 配置后台克隆成功"
fi

echo "🚀 diy-part1.sh 预处理完毕"
