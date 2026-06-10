// Headless smoke test for LlamaEngine (not shipped in the app):
//   swift run llama-smoke
// Requires the Qwen GGUF model downloaded to Application Support.
import Foundation
import LlamaEngine
import MurmurCore
import RefineKit

guard LlamaModelStore.isDownloaded() else {
    print("SKIP: model not downloaded at \(LlamaModelStore.modelURL().path)")
    exit(2)
}

let engine = LlamaEngine()
let refiner = LLMRefiner(engine: engine, mode: .prose)
let transcript = "um so basically i i think we should uh we should ship the the feature on friday no wait thursday"

print("input:  \(transcript)")
let started = Date()
do {
    let cleaned = try await refiner.refine(transcript)
    let elapsed = Date().timeIntervalSince(started)
    print("output: \(cleaned)")
    print(String(format: "time:   %.2fs (includes model load)", elapsed))
    await engine.unload()
    exit(0)
} catch {
    print("FAIL: \(error)")
    await engine.unload()
    exit(1)
}
