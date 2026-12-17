# KEYI GPU 组件

KEYI 可译「高级 → 显卡加速」按钮下载的文件，只给带 AMD 独显的 Intel Mac 用。
由 main 分支的 `Scripts/build-llama-vulkan.sh` 与 `Scripts/package-gpu-component.sh` 生成，
含 llama.cpp b12032（MIT）和 MoltenVK 1.4.2（Apache-2.0），许可证在压缩包里。
KEYI 按提交地址下载并校验 sha256，所以不要改写这个分支的历史。
