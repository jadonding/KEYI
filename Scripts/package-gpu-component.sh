#!/bin/zsh
# 把 build-llama-vulkan.sh 编好的显卡版打成设置页「显卡加速」按钮下载的压缩包，打印字节数和 sha256。
# 换包后要同步改 Sources/KEYIUI/LocalModelGPU.swift 里的地址、字节数和 sha256。
# 用 ad-hoc 签名，不把开发者证书里的姓名带出去。

set -euo pipefail

SCRIPT_PATH="${(%):-%x}"
VENDOR="${SCRIPT_PATH:A:h:h}/.build/vendor"
NAME="llama-b12032-x64-vulkan"
SOURCE="$VENDOR/$NAME"
STAGE="$VENDOR/gpu-component"
ARCHIVE="$VENDOR/$NAME.tar.gz"

if [[ ! -x "$SOURCE/llama-server" ]]; then
    echo "先运行 Scripts/build-llama-vulkan.sh。" >&2
    exit 1
fi
rm -rf "${STAGE:?}"
mkdir -p "$STAGE/$NAME"
for FILE in llama-server libllama-server-impl.dylib libllama-common.0.dylib libmtmd.0.dylib libllama.0.dylib \
    libggml.0.dylib libggml-cpu.0.dylib libggml-blas.0.dylib libggml-base.0.dylib \
    libggml-vulkan.0.dylib libMoltenVK.dylib; do
    cp -L "$SOURCE/$FILE" "$STAGE/$NAME/$FILE"
    strip -x "$STAGE/$NAME/$FILE" 2>/dev/null
    codesign --force --timestamp=none --sign - "$STAGE/$NAME/$FILE" 2>/dev/null
done
cp "$SOURCE/LICENSE" "$STAGE/$NAME/llama.cpp-LICENSE"
cp "$SOURCE/MoltenVK-LICENSE" "$STAGE/$NAME/MoltenVK-LICENSE"
"$STAGE/$NAME/llama-server" --version >&2
COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -cf - -C "$STAGE" "$NAME" | gzip -9n > "$ARCHIVE"
echo "$ARCHIVE"
echo "bytes  $(stat -f %z "$ARCHIVE")"
echo "sha256 $(shasum -a 256 "$ARCHIVE" | cut -d ' ' -f 1)"
