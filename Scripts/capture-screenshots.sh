#!/bin/bash
# capture-screenshots.sh
#
# 自动化截图 STypst 主窗口：4 主题 × 2 外观 + 欢迎页，共 9 张 PNG。
# 输出到 /tmp/stypst-shots/。
#
# 实现方式：在 app 内做渲染（NSView.cacheDisplay → bitmapImageRep → PNG），
# 不依赖屏幕录制权限，普通用户 shell 也能跑。
#
# 用法：
#   1. 部署 STypst.app 到 /Applications/
#   2. bash Scripts/capture-screenshots.sh
#   3. 查看 /tmp/stypst-shots/

set -euo pipefail

OUT_DIR="/tmp/stypst-shots"
APP_PATH="/Applications/STypst.app"
APP_BUNDLE_ID="com.stypst.app"

if [ ! -d "$APP_PATH" ]; then
    echo "ERROR: $APP_PATH not found. Deploy first." >&2
    exit 1
fi

# 退出旧实例
osascript -e "tell application id \"$APP_BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
sleep 1

# 清空旧图
rm -f "$OUT_DIR"/*.png 2>/dev/null || true
mkdir -p "$OUT_DIR"

echo "Capturing 9 screenshots (4 themes × 2 appearances + welcome)..."
echo "This takes ~25 seconds. The app will quit on its own."
echo ""

# 启动 app 并注入 STYPST_CAPTURE=1
STYPST_CAPTURE=1 open "$APP_PATH"

# 等 app 跑完自己退出
WAITED=0
while pgrep -x STypst >/dev/null 2>&1; do
    sleep 1
    WAITED=$((WAITED + 1))
    if [ "$WAITED" -gt 60 ]; then
        echo "ERROR: app didn't quit in 60s" >&2
        osascript -e "tell application id \"$APP_BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
        exit 1
    fi
done

echo ""
echo "Done. Output:"
ls -lh "$OUT_DIR"/*.png 2>/dev/null | awk '{print "  " $9 " (" $5 ")"}'
