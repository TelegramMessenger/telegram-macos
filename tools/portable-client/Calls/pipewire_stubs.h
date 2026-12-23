#pragma once

#include <map>
#include <string>
#include <vector>

namespace modules_portal {

enum StubModules { kModulePipewire };
using StubPathMap = std::map<StubModules, std::vector<std::string>>;

bool InitializeStubs(const StubPathMap &paths);

}
