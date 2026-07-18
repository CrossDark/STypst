#!/bin/bash
# sync-tree-sitter-queries.sh
#
# 同步 STypst/Resources/tree-sitter-overrides/ 里的高亮 .scm 到
# SourcePackages/checkouts/CodeEditLanguages/.../highlights.scm，
# 让 Xcode 构建时使用我们的覆盖版本。
#
# 调用时机：
#   - xcodebuild 之前手动跑（每次 vendor 重置后必跑）
#   - 或通过 project.yml 的 preBuildScripts 自动跑（推荐）
#
# 退出码：
#   0 同步成功（或无需同步）
#   1 找不到 SourcePackages checkout

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$(pwd)"

OVERRIDES_DIR="$REPO_ROOT/STypst/Resources/tree-sitter-overrides"
if [ ! -d "$OVERRIDES_DIR" ]; then
    echo "No overrides directory at $OVERRIDES_DIR — nothing to sync."
    exit 0
fi

# 找所有 SourcePackages/checkouts/CodeEditLanguages（可能有多个 DerivedData）
CHECKOUTS=$(find ~/Library/Developer/Xcode/DerivedData \
    -type d -path "*/SourcePackages/checkouts/CodeEditLanguages" \
    2>/dev/null || true)

if [ -z "$CHECKOUTS" ]; then
    echo "No SourcePackages/checkouts/CodeEditLanguages found." >&2
    echo "  Run xcodebuild once first, then re-run this script." >&2
    exit 1
fi

UPDATED=0
for checkout in $CHECKOUTS; do
    for lang in markdown markdown-inline typst; do
        src="$OVERRIDES_DIR/$lang/highlights.scm"
        if [ ! -f "$src" ]; then
            continue
        fi
        dest_dir="$checkout/Sources/CodeEditLanguages/Resources/tree-sitter-$lang"
        mkdir -p "$dest_dir"
        dest="$dest_dir/highlights.scm"
        if [ ! -f "$dest" ] || ! cmp -s "$src" "$dest"; then
            # SourcePackages/checkouts 里的文件 SPM 设为只读，先解除再写
            [ -f "$dest" ] && chmod u+w "$dest" 2>/dev/null || true
            cp "$src" "$dest"
            echo "synced: $lang → $dest"
            UPDATED=$((UPDATED + 1))
        fi
    done
done

if [ "$UPDATED" -eq 0 ]; then
    echo "tree-sitter overrides: already up to date."
else
    echo "tree-sitter overrides: synced $UPDATED file(s)."
fi
