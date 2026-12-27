#pragma once

#include <fstream>
#include <string>

namespace call_engine {

inline std::string soundID(const std::string &name, const std::string &folder = "/sys/class/sound") {
    constexpr int mostCards = 256;
    const std::string start = "hw:CARD=", middle = ",DEV=";
    const auto end = name.find(middle);
    if (name.compare(0, start.size(), start) != 0 || end == std::string::npos) {
        return name;
    }
    const auto card = name.substr(start.size(), end - start.size());
    for (int number = 0; number != mostCards; ++number) {
        std::ifstream file(folder + "/card" + std::to_string(number) + "/id");
        std::string id;
        if (std::getline(file, id) && id == card) {
            return "hw:" + std::to_string(number) + "," + name.substr(end + middle.size());
        }
    }
    return name;
}

}
