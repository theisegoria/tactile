// ABI 0.5 document decoding shared by the macOS engine integrations.
// Keep the new imports weak so loaders can still open a plugin with ABI 0.4.
#pragma once
#include "tactile.h"

#if defined(__APPLE__)
extern "C" {
__attribute__((weak_import)) decltype(tactile_trigger_from_document) tactile_trigger_from_document;
__attribute__((weak_import)) decltype(tactile_trigger_from_document_file) tactile_trigger_from_document_file;
}
#endif

namespace tactile_documents {
struct Result {
    int32_t code = TACTILE_ERR_VERSION;
    tactile_trigger_effect effect{};
    int32_t side = -1;
};

inline Result resolve(const char* source, const char* id, bool file) {
    Result out;
    const auto abi = tactile_abi_version();
    if ((abi >> 16) != TACTILE_ABI_VERSION_MAJOR || (abi & 0xffff) < 5) return out;
#if defined(__APPLE__)
    if (!tactile_trigger_from_document || !tactile_trigger_from_document_file) return out;
#endif
    const char* key = id && *id ? id : nullptr;
    out.code = file ? tactile_trigger_from_document_file(source, key, &out.effect, &out.side)
                    : tactile_trigger_from_document(source, 0, key, &out.effect, &out.side);
    return out;
}
} // namespace tactile_documents
