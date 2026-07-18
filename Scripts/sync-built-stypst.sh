#!/bin/sh
# Build 完后同步到所有 STypst.app 位置:
#   1. /Applications/STypst.app(用户最常用)
#   2. Xcode 所有的 DerivedData/STypst-*/Build/Products/Debug/STypst.app(Xcode Run)
#   注:跳过 BUILT_PRODUCTS_DIR 自己(就是 source,rm 会把自己删了)
#
# 防止"修了代码但 Xcode Run 还跑旧 dylib"问题(用户多次踩坑)。
set -e

# 当前 build 出来的 STypst.app
SRC="${BUILT_PRODUCTS_DIR}/${WRAPPER_NAME}"
if [ ! -d "${SRC}" ]; then
    echo "[sync-built-stypst] BUILT_PRODUCTS_DIR not found: ${SRC}"
    exit 0
fi

# 1. /Applications/
if [ -d "/Applications/STypst.app" ] || mkdir -p /Applications 2>/dev/null; then
    rm -rf /Applications/STypst.app
    cp -R "${SRC}" /Applications/STypst.app
    echo "[sync-built-stypst] /Applications/STypst.app → $(stat -f '%Sm' /Applications/STypst.app/Contents/MacOS/STypst.debug.dylib 2>/dev/null || echo '?')"
fi

# 2. 所有 Xcode DerivedData/STypst-*/Build/Products/Debug/STypst.app
#    跳过 BUILT_PRODUCTS_DIR(就是 source)
DD_ROOT="${HOME}/Library/Developer/Xcode/DerivedData"
if [ -d "${DD_ROOT}" ]; then
    for app in "${DD_ROOT}"/STypst-*/Build/Products/Debug/STypst.app; do
        if [ -d "${app}" ] && [ "${app}" != "${SRC}" ]; then
            rm -rf "${app}"
            cp -R "${SRC}" "${app}"
            echo "[sync-built-stypst] ${app} → $(stat -f '%Sm' "${app}/Contents/MacOS/STypst.debug.dylib" 2>/dev/null || echo '?')"
        fi
    done
fi

echo "[sync-built-stypst] done"
