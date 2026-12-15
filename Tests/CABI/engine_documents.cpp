// Decode documents without a controller. An explicit 0.4 fixture verifies
// that the C++ bridge also links and fails cleanly with neither new symbol.
#include "tactile_documents.hpp"
#include <cassert>
#include <cstring>
#include <fstream>

#ifdef TACTILE_LEGACY_FIXTURE
int main() {
    assert(tactile_abi_version() == 4);
    for (bool file : {false, true}) {
        auto out = tactile_documents::resolve("", "", file);
        assert(out.code == TACTILE_ERR_VERSION && out.side == -1);
    }
}
#else
int main(int argc, char** argv) {
    assert(argc == 2);
    const char* doc = R"({"format":"tactile.trigger","schemaVersion":1,"name":"binding","effects":[
        {"id":"first","side":"left","effect":{"type":"feedback","position":3,"strength":5}},
        {"id":"休止","effect":{"type":"off"}}]})";
    std::ofstream(argv[1]) << doc;
    for (bool file : {false, true}) {
        const auto source = file ? argv[1] : doc;
        const auto first = tactile_documents::resolve(source, "", file);
        tactile_trigger_effect expected{};
        assert(tactile_trigger_feedback(3, 5, &expected) == TACTILE_OK);
        assert(first.code == TACTILE_OK && first.side == TACTILE_TRIGGER_LEFT);
        assert(std::memcmp(first.effect.bytes, expected.bytes, 11) == 0);
        const auto second = tactile_documents::resolve(source, "休止", file);
        assert(second.code == TACTILE_OK && second.side == -1 && second.effect.bytes[0] == 5);
        const auto missing = tactile_documents::resolve(source, "missing", file);
        assert(missing.code == TACTILE_ERR_NOT_FOUND && missing.side == -1);
    }
    assert(tactile_documents::resolve("{", nullptr, false).code == TACTILE_ERR_INVALID_ARGUMENT);
}
#endif
