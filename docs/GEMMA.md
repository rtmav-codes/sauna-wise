# Gemma on iPhone

**iOS 17+ prototype, checked 21 December 2026.** SaunaWise uses Gemma 3 270M IT Q8 with LiteRT-LM 0.21.0 on CPU. The runtime targets iOS 15+. Loading this specific model, generating accurate recaps and staying within an iPhone's memory limit still need device testing. See [Session summaries](SUMMARIES.md) for app controls.

## Get the exact model in Files

The optional 304 MB download needs internet access and an individual Hugging Face account. Once imported, the model can run offline. Skipping the download leaves calculated recaps available.

1. In Safari, sign in to Hugging Face and open [litert-community/gemma-3-270m-it](https://huggingface.co/litert-community/gemma-3-270m-it). Use this repository even if you already have access to another Gemma checkpoint.
2. Read the [Gemma Terms of Use](https://gemma.ai/resources/terms/) and [Prohibited Use Policy](https://gemma.ai/resources/prohibited-use/). Review the information the form shares with the publisher. Submit the agreement only if you accept. This repository lists automatic approval. [Hugging Face grants access per user through the browser](https://huggingface.co/docs/hub/models-gated#access-gated-models-as-a-user).
3. In the same signed-in browser, [download the pinned generic Q8 file](https://huggingface.co/litert-community/gemma-3-270m-it/resolve/9d2093270fb5aa49a986b49b5779d763dde7b630/gemma3-270m-it-q8.litertlm?download=true). In the [file list](https://huggingface.co/litert-community/gemma-3-270m-it/tree/main), the exact name is **`gemma3-270m-it-q8.litertlm`**. Skip the Qualcomm, MediaTek, web and `.task` variants. The [LiteRT-LM container](https://developers.google.com/edge/litert-lm/file_builder) includes the tokenizer.
4. Wait for the download to finish. Open [Safari Downloads](https://support.apple.com/en-us/102440) or use Files → Browse → your [download location](https://support.apple.com/guide/iphone/iphb3100d149/ios) → Downloads. If the file is in iCloud Drive, make sure it is local before going offline. Select it in the Files picker. Keep account details and tokens out of SaunaWise.

If access fails, revisit the model page in the same browser and check the account and agreement. Discard any saved login page, partial file or renamed substitute. An anonymous HEAD request to the pinned link returned HTTP 401 with zero body bytes.

| Check | Expected value from [revision metadata](https://huggingface.co/api/models/litert-community/gemma-3-270m-it/revision/9d2093270fb5aa49a986b49b5779d763dde7b630?blobs=true) |
| --- | --- |
| Repository revision | `9d2093270fb5aa49a986b49b5779d763dde7b630` |
| Model bytes | 304,005,120 (304 MB, about 290 MiB) |
| Model SHA-256 (`lfs.sha256`) | `757e9119fa5bd667a2774fb470ac4afcd3190a21c677f8e69a5d6bc908abdd63` |

These values come from the publisher's file entry. No weights were downloaded or hashed in this review. Verify the size and SHA-256 of the staged copy before handing it to the runtime. A new revision needs a fresh metadata and compatibility check.

## Why this combination

- **Model.** Google's [model list](https://gemma.ai/models/) and [270M release](https://developers.googleblog.com/en/introducing-gemma-3-270m/) identify its smallest general instruction-tuned, text-only Gemma for mobile. A short rewrite of calculated facts suits the task. Exact timing and wording still require validation. FunctionGemma targets tool calls and EmbeddingGemma produces vectors.
- **iPhone evidence.** Google [lists Gemma 3 270M for LiteRT](https://developers.google.com/edge/litert/genai/overview) and [supports iOS CPU and GPU in LiteRT-LM](https://developers.google.com/edge/litert-lm/overview). The [270M card](https://huggingface.co/litert-community/gemma-3-270m-it#use-the-models) describes GPU work as pending and links to MediaPipe. Google's [old iOS inference guide](https://ai.google.dev/edge/mediapipe/solutions/genai/llm_inference/ios) now redirects to LiteRT-LM. The [iPhone 17 Pro benchmarks](https://developers.google.com/edge/litert-lm/models/gemma-4) cover larger Gemma 4 variants. No verified speed, peak RAM or minimum iPhone is available here for this 270M file.
- **Apple options.** Direct LiteRT-LM runs independently of Apple Intelligence. Apple's [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) uses Apple's model on eligible devices from iOS 26. Google's [Foundation Models adapter](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/swift/apple_fm/LiteRTLanguageModel.swift#L36-L49) requires iOS 27 and compiler 6.4 or later. [Core ML](https://developer.apple.com/documentation/coreml/integrating-a-core-ml-model-into-your-app) and [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) would need separately prepared model assets.

## SaunaWise's local Swift package

[GemmaRuntime/Package.swift](../Packages/GemmaRuntime/Package.swift) targets iOS 17 and pins only Google's `CLiteRTLM` binary. This avoids cloning the full LiteRT-LM repository or fetching its macOS archive. Google's [upstream Swift package](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/Package.swift) supplies the reference URL and checksum. Its [XCFramework build rule](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/swift/BUILD#L174-L196) specifies arm64 device and simulator slices. Keep the dependency off the Watch target.

| Runtime check | Expected value from [Google's v0.21.0 release metadata](https://api.github.com/repos/google-ai-edge/LiteRT-LM/releases/tags/v0.21.0) |
| --- | --- |
| iOS build artifact | [CLiteRTLM.xcframework.zip](https://github.com/google-ai-edge/LiteRT-LM/releases/download/v0.21.0/CLiteRTLM.xcframework.zip) |
| Compressed bytes | 100,604,215. Measure installed app size separately. |
| Archive SHA-256 | `1bc82b9f478bd4dff4435adf8c23ebf499aa1891c44240a79476b916c7fa5ec5` |

[GemmaRuntime.swift](../Packages/GemmaRuntime/Sources/GemmaRuntime/GemmaRuntime.swift) exposes `static func respond(model: URL, prompt: String) throws -> String`. It calls the C API directly. On upgrades, check these interfaces alongside the binary checksum.

- [Engine settings](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/c/engine.h#L789-L859) select `cpu`, a temporary cache directory and 512 total tokens for input and output. Each call creates a fresh engine and conversation.
- [Gemma 3 instructions](https://gemma.ai/get-started/prompt-formatting/#system-instructions) go in the user turn with the facts. The wrapper [limits generation to 96 tokens](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/c/conversation.h#L387-L398), calls [`litert_lm_conversation_send_message`](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/c/conversation.h#L510-L563) and extracts text parts from the JSON response.
- The send blocks. Run one request at a time off the UI thread. The wrapper checks cancellation after engine creation. A Swift task cancellation during the send can leave native work running. Discard late or invalid output.

## Storage, licensing and verification

- **Storage.** Two full copies in Files and app storage total 608,010,240 bytes before caches and staging. Allow space for replacement. Balance [security-scoped file access](https://developer.apple.com/documentation/swiftui/view/fileimporter%28ispresented%3Aallowedcontenttypes%3Aoncompletion%3A%29), copy incrementally, [exclude replaceable data from backup](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup) and allow removal of the app copy and caches.
- **Distribution.** The [runtime license](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.21.0/LICENSE) is Apache 2.0. Gemma 3 weights have separate [terms, sections 1 and 3](https://gemma.ai/resources/terms/). Keep weights user-supplied. Before any redistribution, review enforceable use restrictions, recipient notices, a copy of the agreement, marking changes and the required `Notice` file for non-hosted distribution. Hosted Gemma access also falls under the distribution definition. Ship executable code with the app and check [App Review guidelines 2.5.2 and 4.2.3](https://developer.apple.com/app-store/review/guidelines/) and [privacy manifests](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files) before release.
- **Memory.** File size excludes working buffers, cache allocations and the rest of the app. [Available process memory](https://developer.apple.com/documentation/os/os_proc_available_memory) varies during use. iOS [can terminate the app](https://developer.apple.com/documentation/xcode/reducing-your-app-s-memory-use/) before any fallback runs. A [simulator memory gauge](https://developer.apple.com/documentation/xcode/gathering-information-about-memory-use) cannot qualify a phone.

For device testing, use a release build offline on a physical iOS 17 device and a current iPhone. Record hardware, OS, runtime, model digest, token limits, cold and warm latency, peak memory and accepted replies for the [four synthetic comparisons](../tests/ai.swift). Check the one-second difference from `02:09` to `02:10`. Test relaunch, cancellation, removal, a corrupt import and low storage. Preserve the calculated result on failure. Any cloud request through Go requires an explicit action for that recap.
