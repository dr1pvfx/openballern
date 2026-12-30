#if os(macOS) && arch(arm64)
import Combine
import CryptoKit
import Foundation
import llama
import os

/// The app embeds the inference engine. Only the opt-in download fetches data,
/// and only the pinned GGUF is ever handed to the native model loader.
enum CoachWeights: String, CaseIterable {
    case mini, classic

    var title: String { self == .mini ? "Qwen3.5 0.8B" : "Qwen2.5 1.5B" }
    var source: URL {
        switch self {
        case .mini:
            URL(string: "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/6ab461498e2023f6e3c1baea90a8f0fe38ab64d0/Qwen3.5-0.8B-Q4_K_M.gguf")!
        case .classic:
            URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf")!
        }
    }
    var license: URL {
        self == .mini ? URL(string: "https://huggingface.co/Qwen/Qwen3.5-0.8B/blob/main/LICENSE")! :
            URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/blob/91cad51170dc346986eccefdc2dd33a9da36ead9/LICENSE")!
    }
    var bytes: Int { self == .mini ? 532_517_120 : 1_117_320_736 }
    var digest: String {
        self == .mini ? "bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517" :
            "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
    }
    var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenZwift/Coach/\(source.lastPathComponent)")
    }
    // The Qwen3.5 chat template closes the thinking block for direct answers.
    var responsePrefix: String { self == .mini ? "<think>\n\n</think>\n\n" : "" }

    static func verify(_ url: URL, size: Int = classic.bytes, sha256: String = classic.digest) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func download(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await Self.stage(from: source, in: file.deletingLastPathComponent(), bytes: bytes, digest: digest,
                             progress: progress)
    }

    static func stage(from source: URL, in directory: URL, bytes: Int, digest: String,
                      configuration: URLSessionConfiguration = .ephemeral,
                      progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try Task.checkCancellation()
        // Keep the staging file and destination on the same volume for an atomic move.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(UUID().uuidString)
        do {
            let delegate = CoachDownload(bytes: bytes, staged: staged, progress: progress)
            try await delegate.fetch(source, configuration: configuration)
            try Task.checkCancellation()
            progress(1)
            try verify(staged, size: bytes, sha256: digest)
            try Task.checkCancellation()
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }
}

private final class CoachDownload: NSObject, URLSessionDownloadDelegate {
    let bytes: Int
    let staged: URL
    let progress: @Sendable (Double) -> Void
    private let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, Error>?>(initialState: nil)

    init(bytes: Int, staged: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.bytes = bytes
        self.staged = staged
        self.progress = progress
    }

    func fetch(_ source: URL, configuration: URLSessionConfiguration) async throws {
        // The async download(from:delegate:) helper does not forward didWriteData.
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: source)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.withLock { $0 = continuation }
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            // Cancellation can arrive before the continuation is registered.
            if self.pending.withLock({ $0 != nil }) { task.cancel() }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        let continuation = pending.withLock { value in
            defer { value = nil }
            return value
        }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= bytes else { downloadTask.cancel(); return }
        if totalBytesWritten < bytes && totalBytesWritten >> 20 != (totalBytesWritten - bytesWritten) >> 20 {
            progress(Double(totalBytesWritten) / Double(bytes))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // URLSession deletes the temporary file when this callback returns.
        finish(Result {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: location, to: staged)
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}

@MainActor
final class CoachModel: ObservableObject {
    @Published private(set) var weights: CoachWeights
    @Published private(set) var installed: Bool
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var transfer: Task<Void, Never>?
    private var transferID = UUID()
    private var engine: CoachEngine?

    private let preferences: UserDefaults?
    private let checkInstallation: Bool

    init(checkInstallation: Bool, preferences: UserDefaults? = nil) {
        self.checkInstallation = checkInstallation
        self.preferences = preferences
        let saved = preferences?.string(forKey: "coach.weights").flatMap(CoachWeights.init(rawValue:))
        let selected = saved ?? (checkInstallation && FileManager.default.fileExists(atPath: CoachWeights.classic.file.path) ? .classic : .mini)
        weights = selected
        installed = checkInstallation && FileManager.default.fileExists(atPath: selected.file.path)
    }

    func select(_ choice: CoachWeights) {
        guard weights != choice, transfer == nil else { return }
        unload()
        weights = choice
        preferences?.set(choice.rawValue, forKey: "coach.weights")
        installed = checkInstallation && FileManager.default.fileExists(atPath: choice.file.path)
        error = nil
    }

    func download() {
        guard transfer == nil, !installed else { return }
        error = nil
        progress = 0
        let id = UUID()
        transferID = id
        transfer = Task { [self, weights] in
            defer {
                if transferID == id { transfer = nil; progress = nil }
            }
            do {
                let staged = try await weights.download { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.transferID == id, let current = self.progress else { return }
                        self.progress = max(value, current)
                    }
                }
                defer { try? FileManager.default.removeItem(at: staged) }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: staged, to: weights.file)
                installed = true
                preferences?.set(weights.rawValue, forKey: "coach.weights")
            } catch {
                if !Task.isCancelled { self.error = "Download failed. Check your connection and free space, then retry." }
            }
        }
    }

    func cancel() {
        transferID = UUID()
        transfer?.cancel()
        transfer = nil
        progress = nil
    }

    func unload() { engine = nil }

    func remove() {
        unload()
        do {
            if FileManager.default.fileExists(atPath: weights.file.path) {
                let info = try weights.file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.removeItem(at: weights.file)
            }
            installed = false
            error = nil
        } catch { self.error = "Couldn’t remove the model." }
    }

    func generate(_ request: CoachRequest) async throws -> CoachMessage? {
        guard installed, error == nil else { throw CocoaError(.fileNoSuchFile) }
        let worker = engine ?? CoachEngine(weights: weights)
        engine = worker
        do {
            return try await worker.generate(request)
        } catch {
            if !Task.isCancelled, worker === engine {
                self.error = "Can’t load Qwen. Remove the model and download it again."
                unload()
            }
            throw error
        }
    }
}

/// Only weights are reused. Each generation has a private context and sampler,
/// and no partial text reaches the UI or speech synthesizer.
actor CoachEngine {
    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()
    private var model: OpaquePointer?
    private let file: URL
    private let size: Int
    private let digest: String
    private let responsePrefix: String

    init(file: URL? = nil, weights: CoachWeights = .classic, size: Int? = nil, digest: String? = nil) {
        self.file = file ?? weights.file
        self.size = size ?? weights.bytes
        self.digest = digest ?? weights.digest
        responsePrefix = weights.responsePrefix
    }
    deinit { if let model { llama_model_free(model) } }

    func generate(_ request: CoachRequest) throws -> CoachMessage? {
        // A rejected draft is not a model load error. Try one shorter rewrite.
        for retry in [false, true] {
            if let draft = try decode(request.prompt(retry: retry), retry: retry),
               let cue = request.validate(draft, retry: retry) {
                return cue
            }
        }
        return nil
    }

    func decode(_ input: String, retry: Bool) throws -> String? {
        let prompt = input + responsePrefix
        try Task.checkCancellation()
        let failure = CocoaError(.fileReadCorruptFile)
        if model == nil {
            try CoachWeights.verify(file, size: size, sha256: digest)
            _ = Self.backend
            var params = llama_model_default_params()
            params.n_gpu_layers = -1
            model = llama_model_load_from_file(file.path, params)
        }
        guard let model, let vocab = llama_model_get_vocab(model) else { throw failure }
        let budget: Int32 = 48
        let capacity: Int32 = 2048
        var tokens = [llama_token](repeating: 0, count: Int(capacity))
        let count = llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &tokens, capacity, false, true)
        guard count > 0, count <= capacity - budget else { return nil }
        var params = llama_context_default_params()
        params.n_ctx = UInt32(capacity)
        params.n_batch = UInt32(capacity)
        params.n_ubatch = 128
        params.n_threads = 2
        params.n_threads_batch = 2
        try Task.checkCancellation()
        guard let context = llama_init_from_model(model, params) else { return nil }
        defer { llama_free(context) }
        guard let batch = llama_batch_ext_init(context) else { return nil }
        defer { llama_batch_ext_free(batch) }
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { return nil }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(retry ? 0.55 : 0.75))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(retry ? 71 : 42))

        func add(_ token: llama_token, at offset: Int32, logits: Bool) -> Bool {
            var position = offset
            let index = llama_batch_ext_add_token(batch, 0, token)
            return index >= 0 && llama_batch_ext_set_pos(batch, index, &position) &&
                llama_batch_ext_set_output_logits(batch, index, logits)
        }
        for i in 0..<count {
            guard add(tokens[Int(i)], at: i, logits: i == count - 1) else { return nil }
        }
        var answer: [llama_token] = []
        for i in 0..<budget {
            try Task.checkCancellation()
            guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { return nil }
            let token = llama_sampler_sample(sampler, context, -1)
            guard token >= 0, token < llama_vocab_n_tokens(vocab) else { return nil }
            if llama_vocab_is_eog(vocab, token) {
                guard !answer.isEmpty else { return nil }
                // Decode all pieces together so UTF-8 characters can span tokens.
                var bytes = [CChar](repeating: 0, count: 512)
                let n = llama_detokenize(vocab, answer, Int32(answer.count), &bytes, 512, false, false)
                guard n > 0 else { return nil }
                return String(bytes: bytes.prefix(Int(n)).map { UInt8(bitPattern: $0) }, encoding: .utf8)
            }
            guard !llama_vocab_is_control(vocab, token) else { return nil }
            answer.append(token)
            llama_batch_ext_clear(batch)
            guard add(token, at: count + i, logits: true) else { return nil }
        }
        return nil // No end token. Never display a truncated instruction.
    }
}
#endif
