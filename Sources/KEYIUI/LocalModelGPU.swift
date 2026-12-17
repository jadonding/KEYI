import Foundation
import KEYICore
import Metal

/// 这台 Mac 上能给本地模型用的独立显卡。只有 Intel Mac 需要另装组件：Apple 芯片的 llama-server 自带 Metal。
enum LocalModelGPU {
    struct Candidate: Equatable, Sendable {
        let name: String
        let isLowPower: Bool
        let supportsMac2: Bool
        let memoryBytes: UInt64
    }

    /// Hy-MT2 加 8192 上下文实测占 2.6 GB 显存，留一点给界面。
    static let requiredMemoryBytes: UInt64 = 3 << 30

    static func detect() -> String? {
        #if arch(x86_64)
        return usable(MTLCopyAllDevices().map {
            Candidate(
                name: $0.name,
                isLowPower: $0.isLowPower,
                supportsMac2: $0.supportsFamily(.mac2),
                memoryBytes: $0.recommendedMaxWorkingSetSize
            )
        })
        #else
        return nil
        #endif
    }

    /// 只认 AMD 独显：核显比 CPU 快不了多少。有几块时取显存最大的。
    static func usable(_ candidates: [Candidate]) -> String? {
        candidates
            .filter {
                ($0.name.contains("AMD") || $0.name.contains("Radeon"))
                    && !$0.isLowPower && $0.supportsMac2 && $0.memoryBytes >= requiredMemoryBytes
            }
            .max { $0.memoryBytes < $1.memoryBytes }?
            .name
    }
}

enum LocalModelGPUComponentError: LocalizedError, Equatable {
    case unpackFailed
    case startFailed

    var errorDescription: String? {
        let strings = InterfaceStrings.current
        return switch self {
        case .unpackFailed: strings.gpuUnpackFailed
        case .startFailed: strings.gpuStartFailed
        }
    }
}

/// 「显卡加速」按钮装的组件：编好的 Vulkan 版 llama-server 和它的库（Scripts/package-gpu-component.sh 打的包）。
/// 下载、续传、校验用本地模型那一套；sha256 对上才解压，解压检查过才改名到正式目录，所以目录在就是装好了。
struct LocalModelGPUComponent: Sendable {
    static let directoryName = "llama-b12032-x64-vulkan"
    static let archive = LocalTranslationModel(
        tier: .standard,
        displayName: "Vulkan",
        summary: "",
        fileName: directoryName + ".tar.gz",
        byteCount: 23_780_241,
        sha256: "01d2673e5112befc9a7af8122e454586112b180b4a35b100fdfed328db2f9f00",
        downloadURLs: [],
        usesSceneContext: false
    )
    /// 按提交号取，文件不会在原地址被换掉；分支 `gpu-component` 只放这个包。
    static let source = LocalModelDownloadNode(
        id: "github",
        name: "GitHub",
        baseURL: "https://raw.githubusercontent.com/jadonding/KEYI/f90774544406c5ed1e85ba692d736c28c2ebbf52/"
    )

    let storage: LocalModelStorage
    let package: LocalTranslationModel
    let node: LocalModelDownloadNode

    init(storage: LocalModelStorage, package: LocalTranslationModel = archive, node: LocalModelDownloadNode = source) {
        self.storage = storage
        self.package = package
        self.node = node
    }

    static var standard: LocalModelGPUComponent {
        LocalModelGPUComponent(storage: LocalModelStorage(
            directory: LocalModelStorage.standard.directory.deletingLastPathComponent()
                .appendingPathComponent("Components", isDirectory: true)
        ))
    }

    private var directory: URL {
        storage.directory.appendingPathComponent(Self.directoryName, isDirectory: true)
    }

    /// 装好时的 llama-server；没装为 nil。
    var helperURL: URL? {
        let helper = directory.appendingPathComponent("llama-server")
        return FileManager.default.isExecutableFile(atPath: helper.path) ? helper : nil
    }

    func install(session: URLSession = .shared, progress: @escaping @Sendable (Int64) -> Void) async throws {
        guard helperURL == nil else { return }
        try await LocalModelDownloader(storage: storage, session: session).download(
            package,
            plan: LocalModelDownloadPlan(nodes: [node], probeFirst: false),
            progress: progress
        )
        defer { try? storage.delete(package) }
        try await unpack()
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func unpack() async throws {
        let files = FileManager.default
        let staging = storage.directory.appendingPathComponent(".unpack-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        let archive = storage.fileURL(for: package)
        let status = try await Task.detached {
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xzf", archive.path, "-C", staging.path]
            tar.standardOutput = FileHandle.nullDevice
            tar.standardError = FileHandle.nullDevice
            try tar.run()
            tar.waitUntilExit()
            return tar.terminationStatus
        }.value
        let unpacked = staging.appendingPathComponent(Self.directoryName, isDirectory: true)
        guard status == 0,
              files.isExecutableFile(atPath: unpacked.appendingPathComponent("llama-server").path),
              files.fileExists(atPath: unpacked.appendingPathComponent(LocalModelServer.vulkanLibraryName).path) else {
            throw LocalModelGPUComponentError.unpackFailed
        }
        try Task.checkCancellation()
        try remove()
        try files.moveItem(at: unpacked, to: directory)
    }
}

/// 「显卡加速」这一行的状态。
enum LocalModelGPUState: Equatable {
    /// 没有能用的独显，不显示这一行。
    case unsupported
    /// KEYI 打包时已经带了显卡版，不用装。
    case bundled
    case available
    case downloading(Int64)
    case installed
}
