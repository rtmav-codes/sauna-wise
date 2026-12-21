import CLiteRTLM
import Foundation

// The C API blocks. Call from a non-main actor, one request at a time.
// A fresh conversation keeps earlier journal entries out of the context.
public enum GemmaRuntime {
    private enum Failure: Error { case unavailable }

    private static func check(_ status: LiteRtLmStatusCode) throws {
        guard status == kLiteRtLmStatusOk else { throw Failure.unavailable }
    }

    public static func respond(model: URL, prompt: String) throws -> String {
        var settings, engine, config, conversation, options, reply: OpaquePointer?
        try check(litert_lm_engine_settings_create(model.path, "cpu", nil, nil, &settings))
        defer { litert_lm_engine_settings_delete(settings) }
        try check(litert_lm_engine_settings_set_max_num_tokens(settings, 512))
        try check(litert_lm_engine_settings_set_cache_dir(settings, NSTemporaryDirectory()))
        try check(litert_lm_engine_create(settings, &engine))
        defer { litert_lm_engine_delete(engine) }
        try Task.checkCancellation()

        try check(litert_lm_conversation_config_create(&config))
        defer { litert_lm_conversation_config_delete(config) }
        try check(litert_lm_conversation_create(engine, config, &conversation))
        defer { litert_lm_conversation_delete(conversation) }
        try check(litert_lm_conversation_optional_args_create(&options))
        defer { litert_lm_conversation_optional_args_delete(options) }
        try check(litert_lm_conversation_optional_args_set_max_output_tokens(options, 96))
        let body = try JSONSerialization.data(withJSONObject: [
            "role": "user", "content": [["type": "text", "text": prompt]]
        ])
        try check(litert_lm_conversation_send_message(conversation, String(decoding: body, as: UTF8.self),
                                                       nil, options, &reply))
        defer { litert_lm_json_response_delete(reply) }
        var json: UnsafePointer<CChar>?
        try check(litert_lm_json_response_get_string(reply, &json))
        guard let json, let text = String(validatingUTF8: json) else { throw Failure.unavailable }
        struct Message: Decodable {
            struct Part: Decodable { let type: String; let text: String? }
            let content: [Part]
        }
        let message = try JSONDecoder().decode(Message.self, from: Data(text.utf8))
        return message.content.filter { $0.type == "text" }.compactMap(\.text).joined()
    }
}
