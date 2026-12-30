#if os(macOS) && arch(arm64)
import Combine
import CryptoKit
import Foundation
import llama

/// The app embeds the inference engine. Only the opt-in download fetches data,
/// and only the pinned GGUF is ever handed to the native model loader.
struct CoachWeights {
    static let source = URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf")!
    static let bytes = 1_117_320_736
    static let digest = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Coach/\(source.lastPathComponent)")

    static func verify(_ url: URL, size: Int = bytes, sha256: String = digest) throws {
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

    static func download(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let delegate = CoachDownload(progress: progress)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (url, response) = try await session.download(from: source, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: url) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        progress(1)
        try verify(url)
        try Task.checkCancellation()
        // Keep the staging file and destination on the same volume for an atomic move.
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: url, to: staged)
        return staged
    }
}

private final class CoachDownload: NSObject, URLSessionDownloadDelegate {
    let progress: @Sendable (Double) -> Void
    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > CoachWeights.bytes { downloadTask.cancel() }
        if totalBytesWritten >> 20 != (totalBytesWritten - bytesWritten) >> 20 {
            progress(Double(totalBytesWritten) / Double(CoachWeights.bytes))
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}

@MainActor
final class CoachModel: ObservableObject {
    @Published private(set) var installed: Bool
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var transfer: Task<Void, Never>?
    private var transferID = UUID()
    private var engine: CoachEngine?

    init(checkInstallation: Bool) {
        installed = checkInstallation && FileManager.default.fileExists(atPath: CoachWeights.file.path)
    }

    func download() {
        guard transfer == nil, !installed else { return }
        error = nil
        progress = 0
        let id = UUID()
        transferID = id
        transfer = Task { [self] in
            defer {
                if transferID == id { transfer = nil; progress = nil }
            }
            do {
                let staged = try await CoachWeights.download { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.transferID == id, let current = self.progress else { return }
                        self.progress = max(value, current)
                    }
                }
                defer { try? FileManager.default.removeItem(at: staged) }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: staged, to: CoachWeights.file)
                installed = true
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
            if FileManager.default.fileExists(atPath: CoachWeights.file.path) {
                let info = try CoachWeights.file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.removeItem(at: CoachWeights.file)
            }
            installed = false
            error = nil
        } catch { self.error = "Couldn’t remove the model." }
    }

    func generate(_ request: CoachRequest) async throws -> CoachMessage? {
        guard installed, error == nil else { throw CocoaError(.fileNoSuchFile) }
        let worker = engine ?? CoachEngine()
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

    init(file: URL = CoachWeights.file) { self.file = file }
    deinit { if let model { llama_model_free(model) } }

    func generate(_ request: CoachRequest) throws -> CoachMessage? {
        try Task.checkCancellation()
        let failure = CocoaError(.fileReadCorruptFile)
        if model == nil {
            try CoachWeights.verify(file)
            _ = Self.backend
            var params = llama_model_default_params()
            params.n_gpu_layers = -1
            model = llama_model_load_from_file(file.path, params)
        }
        guard let model, let vocab = llama_model_get_vocab(model) else { throw failure }
        // A rejected draft is not a model load error. Try one shorter rewrite.
        for retry in [false, true] {
            try Task.checkCancellation()
            let prompt = request.prompt(retry: retry)
            if let draft = try decode(prompt, model: model, vocab: vocab, retry: retry),
               let cue = CoachMessage(draft, resting: request.concern, previous: request.previous),
               !prompt.localizedCaseInsensitiveContains(cue.text) {
                return cue
            }
        }
        return nil
    }

    private func decode(_ prompt: String, model: OpaquePointer, vocab: OpaquePointer, retry: Bool) throws -> String? {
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
