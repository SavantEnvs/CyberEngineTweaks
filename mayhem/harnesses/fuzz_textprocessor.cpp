// Fuzz CET's TextProcessor: the UTF-8 -> FriBidi Arabic shaping / BiDi reorder pass applied to every
// mod-supplied ImGui string, log line and binding name (src/common/TextProcessor.cpp).
// Both public overloads are exercised; the input bytes are the text, verbatim.
#include "common/TextProcessor.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
    const std::string_view text(reinterpret_cast<const char*>(data), size);
    std::string out;
    TextProcessor::Process(text, out);
    const std::string copy = TextProcessor::Process(text);
    (void)copy;
    return 0;
}
