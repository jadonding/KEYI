#!/bin/zsh
# 可选：给带 AMD 独显的 Intel Mac 编译能用显卡的 llama-server（Vulkan，经 MoltenVK 转到 Metal）。
# 官方 x64 包只有 CPU；llama.cpp 自带的 Metal 后端在 AMD 显卡上有输出错乱的报告，所以走 Vulkan。
# 编好后放在 .build/vendor，build-app.sh 在 Intel Mac 上发现它就打包它，没有就用官方 CPU 包。
# 需要 cmake、git、python3；会从 GitHub 下载固定版本的 llama.cpp、shaderc 和 MoltenVK。

set -euo pipefail

if [[ "$(uname -m)" != "x86_64" ]]; then
    echo "只有 Intel Mac 需要这个脚本；Apple 芯片的官方包自带 Metal。" >&2
    exit 2
fi

SCRIPT_PATH="${(%):-%x}"
VENDOR="${SCRIPT_PATH:A:h:h}/.build/vendor"
LLAMA_BUILD="b12032"
LLAMA_COMMIT="dde879bc4f954b809892fd0d660515f42536394a"
SHADERC_COMMIT="159cccb8c9cd6df56050da7c9c8b205c51c878ed"
MOLTENVK_VERSION="v1.4.2"
MOLTENVK_SHA256="f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e"
WORK="$VENDOR/llama-vulkan-work"
OUTPUT="$VENDOR/llama-$LLAMA_BUILD-x64-vulkan"
JOBS="${KEYI_BUILD_JOBS:-8}"

checkout() {
    local url="$1" commit="$2" directory="$3"
    if [[ ! -d "$directory/.git" ]]; then
        git init -q "$directory"
        git -C "$directory" remote add origin "$url"
    fi
    if [[ "$(git -C "$directory" rev-parse -q --verify HEAD || true)" != "$commit" ]]; then
        git -C "$directory" fetch -q --depth 1 origin "$commit"
        git -C "$directory" checkout -q --force "$commit"
    fi
}

mkdir -p "$WORK/moltenvk"
checkout https://github.com/ggml-org/llama.cpp "$LLAMA_COMMIT" "$WORK/llama.cpp"
checkout https://github.com/google/shaderc "$SHADERC_COMMIT" "$WORK/shaderc"
(cd "$WORK/shaderc" && python3 utils/git-sync-deps >/dev/null 2>&1)

ARCHIVE="$WORK/MoltenVK-macos-$MOLTENVK_VERSION.tar"
if [[ ! -f "$ARCHIVE" ]]; then
    curl --fail --location --silent --show-error --output "$ARCHIVE.partial" \
        "https://github.com/KhronosGroup/MoltenVK/releases/download/$MOLTENVK_VERSION/MoltenVK-macos.tar"
    mv "$ARCHIVE.partial" "$ARCHIVE"
fi
if [[ "$(shasum -a 256 "$ARCHIVE" | cut -d ' ' -f 1)" != "$MOLTENVK_SHA256" ]]; then
    echo "错误：MoltenVK $MOLTENVK_VERSION 的 sha256 不符，请删除 $ARCHIVE 后重试。" >&2
    exit 1
fi
tar -xf "$ARCHIVE" -C "$WORK/moltenvk"
MOLTENVK="$WORK/moltenvk/MoltenVK/MoltenVK"
MOLTENVK_DYLIB="$MOLTENVK/dynamic/dylib/macOS/libMoltenVK.dylib"

# 着色器编译器只在构建时用，不进包。
cmake -S "$WORK/shaderc" -B "$WORK/shaderc-build" -DCMAKE_BUILD_TYPE=Release \
    -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON -DSPIRV_SKIP_TESTS=ON >/dev/null
cmake --build "$WORK/shaderc-build" --target glslc_exe -j "$JOBS" >/dev/null
cmake -S "$WORK/shaderc/third_party/spirv-headers" -B "$WORK/spirv-build" \
    -DCMAKE_INSTALL_PREFIX="$WORK/spirv" >/dev/null
cmake --install "$WORK/spirv-build" >/dev/null

# 这个版本的 bfloat16 着色器在新版 glslc 下编不过；AMD 显卡在 macOS 上用不到，关掉它的探测。
perl -0pi -e 's/^    test_shader_extension_support\(\s*"GL_EXT_bfloat16".*?\)\n//ms' \
    "$WORK/llama.cpp/ggml/src/ggml-vulkan/CMakeLists.txt"
# 编出来的文件会发布给别人下载，源码路径里不留本机用户名。
PREFIX_MAP="-ffile-prefix-map=$WORK/="
cmake -S "$WORK/llama.cpp" -B "$WORK/llama-build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH=@loader_path \
    -DGGML_METAL=OFF -DGGML_VULKAN=ON \
    -DGGML_NATIVE=OFF -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON \
    -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_OPENSSL=OFF \
    -DLLAMA_BUILD_NUMBER="${LLAMA_BUILD#b}" \
    -DCMAKE_PREFIX_PATH="$WORK/spirv" \
    -DCMAKE_C_FLAGS="$PREFIX_MAP" -DCMAKE_CXX_FLAGS="$PREFIX_MAP -I$WORK/spirv/include" \
    -DVulkan_INCLUDE_DIR="$MOLTENVK/include" -DVulkan_LIBRARY="$MOLTENVK_DYLIB" \
    -DVulkan_GLSLC_EXECUTABLE="$WORK/shaderc-build/glslc/glslc" >/dev/null
cmake --build "$WORK/llama-build" --target llama-server -j "$JOBS" >/dev/null

rm -rf "${OUTPUT:?}.partial" "${OUTPUT:?}"
mkdir -p "$OUTPUT.partial"
cp -R "$WORK/llama-build/bin/" "$OUTPUT.partial/"
lipo "$MOLTENVK_DYLIB" -thin x86_64 -output "$OUTPUT.partial/libMoltenVK.dylib"
cp "$WORK/llama.cpp/LICENSE" "$OUTPUT.partial/LICENSE"
cp "$WORK/moltenvk/MoltenVK/LICENSE" "$OUTPUT.partial/MoltenVK-LICENSE"
"$OUTPUT.partial/llama-server" --version
mv "$OUTPUT.partial" "$OUTPUT"
echo "$OUTPUT"
