#pragma once

#include <algorithm>
#include <string>
#include <vector>

namespace call_engine {

inline std::string cameraID(const std::string &name, const std::vector<std::string> &ids) {
    const auto lower = [](char letter) { return letter >= 'A' && letter <= 'Z' ? static_cast<char>(letter + 32) : letter; };
    const auto found = std::find_if(ids.begin(), ids.end(), [&](const std::string &id) {
        return !name.empty() && id.size() >= name.size()
            && std::equal(name.begin(), name.end(), id.begin(), [&](char left, char right) { return lower(left) == lower(right); })
            && (id.size() == name.size() || id.compare(name.size(), 2, "#{") == 0);
    });
    return found == ids.end() ? name : *found;
}

}
