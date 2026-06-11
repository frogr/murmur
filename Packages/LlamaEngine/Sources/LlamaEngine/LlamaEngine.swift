import Foundation
import llama
import MurmurCore
import RefineKit

/// llama.cpp-backed LLM engine running a local GGUF model (Qwen3-4B 4-bit by
/// default). Fallback for machines/builds without Apple Foundation Models.
/// Actor: llama contexts are not thread-safe.
public actor LlamaEngine: LLMEngine {
    public nonisolated let engineName = "Qwen3 4B (llama.cpp)"

    private var model: OpaquePointer?
    private var loadedModelPath: String?
    private let log = Log.logger(category: "LlamaEngine")

    private static let contextLength: Int32 = 4096
    private static let maxResponseTokens = 1024

    public init() {}

    deinit {
        if let model {
            llama_model_free(model)
        }
    }

    public var isAvailable: Bool {
        LlamaModelStore.isDownloaded()
    }

    /// Loads the GGUF model once; subsequent calls are cheap.
    public func prepare() throws {
        let path = LlamaModelStore.modelURL().path
        if model != nil, loadedModelPath == path { return }
        guard FileManager.default.fileExists(atPath: path) else {
            throw LLMEngineError.unavailable
        }
        if let model {
            llama_model_free(model)
            self.model = nil
        }

        llama_backend_init()
        llama_log_set({ _, _, _ in }, nil) // silence llama.cpp stderr chatter

        var params = llama_model_default_params()
        params.n_gpu_layers = 99 // fully offload to Metal
        guard let loaded = llama_model_load_from_file(path, params) else {
            throw LLMEngineError.loadFailed("could not load \(LlamaModelStore.modelFileName)")
        }
        model = loaded
        loadedModelPath = path
        log.info("model loaded")
    }

    public func complete(system: String, user: String) async throws -> String {
        try prepare()
        guard let model else { throw LLMEngineError.unavailable }

        // Qwen3 is a hybrid reasoning model that emits a <think>…</think> trace
        // by default. For deterministic, low-latency cleanup we don't want any
        // reasoning: the `/no_think` soft switch disables it, and we strip any
        // residual think block defensively (the template still emits an empty
        // one even when thinking is off).
        let prompt = try applyChatTemplate(model: model, system: system + "\n/no_think", user: user)
        let raw = try generate(model: model, prompt: prompt)
        return Self.stripThinking(raw)
    }

    /// Removes a leading `<think>…</think>` block (including the empty block
    /// Qwen3 emits with thinking disabled) and trims surrounding whitespace.
    static func stripThinking(_ text: String) -> String {
        guard let close = text.range(of: "</think>") else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Only treat it as a think block if the opening tag (or nothing but
        // whitespace) precedes the close — avoids eating legitimate content.
        let head = text[text.startIndex..<close.lowerBound]
        if head.contains("<think>") || head.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(text[close.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Frees the model. Call before process exit: ggml's Metal teardown
    /// asserts if buffers are still alive in atexit handlers.
    public func unload() {
        if let model {
            llama_model_free(model)
            self.model = nil
            loadedModelPath = nil
        }
    }

    // MARK: - llama.cpp plumbing

    private func applyChatTemplate(
        model: OpaquePointer, system: String, user: String
    ) throws -> String {
        let template = llama_model_chat_template(model, nil)

        var result = ""
        try system.withCString { systemC in
            try user.withCString { userC in
                var messages = [
                    llama_chat_message(role: ("system" as NSString).utf8String, content: systemC),
                    llama_chat_message(role: ("user" as NSString).utf8String, content: userC)
                ]
                var buffer = [CChar](repeating: 0, count: (system.utf8.count + user.utf8.count) * 2 + 1024)
                let written = llama_chat_apply_template(
                    template, &messages, messages.count, true, &buffer, Int32(buffer.count)
                )
                guard written > 0 else {
                    throw LLMEngineError.generationFailed("chat template failed")
                }
                if Int(written) >= buffer.count {
                    buffer = [CChar](repeating: 0, count: Int(written) + 1)
                    let rewritten = llama_chat_apply_template(
                        template, &messages, messages.count, true, &buffer, Int32(buffer.count)
                    )
                    guard rewritten > 0 else {
                        throw LLMEngineError.generationFailed("chat template failed")
                    }
                }
                result = String(decoding: buffer.prefix(Int(written)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        return result
    }

    private func generate(model: OpaquePointer, prompt: String) throws -> String {
        guard let vocab = llama_model_get_vocab(model) else {
            throw LLMEngineError.generationFailed("no vocab")
        }

        // Tokenize (two-pass: query size, then fill).
        let utf8Count = Int32(prompt.utf8.count)
        let needed = -llama_tokenize(vocab, prompt, utf8Count, nil, 0, true, true)
        guard needed > 0 else { throw LLMEngineError.generationFailed("tokenization failed") }
        var tokens = [llama_token](repeating: 0, count: Int(needed))
        let count = llama_tokenize(vocab, prompt, utf8Count, &tokens, needed, true, true)
        guard count > 0 else { throw LLMEngineError.generationFailed("tokenization failed") }
        tokens = Array(tokens.prefix(Int(count)))

        // Context sized for prompt + response.
        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = UInt32(min(
            Int(Self.contextLength), tokens.count + Self.maxResponseTokens
        ))
        ctxParams.n_batch = UInt32(max(512, tokens.count))
        guard let ctx = llama_init_from_model(model, ctxParams) else {
            throw LLMEngineError.generationFailed("context init failed")
        }
        defer { llama_free(ctx) }

        guard tokens.count < Int(ctxParams.n_ctx) else {
            throw LLMEngineError.generationFailed("prompt too long")
        }

        // Greedy decoding: deterministic cleanup, no creativity wanted.
        let samplerParams = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(samplerParams) else {
            throw LLMEngineError.generationFailed("sampler init failed")
        }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())

        var batch = llama_batch_get_one(&tokens, Int32(tokens.count))
        var output = Data()
        var generated = 0

        while generated < Self.maxResponseTokens {
            guard llama_decode(ctx, batch) == 0 else {
                throw LLMEngineError.generationFailed("decode failed")
            }
            var token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }

            var piece = [CChar](repeating: 0, count: 128)
            let length = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, true)
            if length > 0 {
                piece.prefix(Int(length)).withUnsafeBufferPointer { buf in
                    buf.baseAddress.map {
                        output.append(UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self), count: Int(length))
                    }
                }
            }
            generated += 1
            batch = llama_batch_get_one(&token, 1)
        }

        return String(decoding: output, as: UTF8.self)
    }
}
