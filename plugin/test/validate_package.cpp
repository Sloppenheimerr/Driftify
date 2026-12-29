// Validates the installed Driftify one-folder package with VISE's own
// header-only package scanner (core/include/vise/mod_package.hpp).
#include <vise/mod_package.hpp>

#include <cstdio>
#include <string>

int main(int argc, char** argv)
{
    const std::string root = argc > 1 ? argv[1] : "C:\\Users\\peyto\\AppData\\Local\\vodka-continued\\packages";
    const auto scan = vise::mod_package::scan_packages(std::filesystem::path(root));
    if (!scan.root_error.empty())
        std::printf("root_error: %s\n", scan.root_error.c_str());
    for (const auto& e : scan.invalid)
        std::printf("INVALID %s: %s\n", e.id.c_str(), e.error.c_str());
    for (const auto& e : scan.active) {
        std::printf("ACTIVE id=%s name=%s version=%s entry=%s plugins=%zu modshop=%zu load_order=%d root=%s\n",
                    e.id.c_str(), e.manifest.name.c_str(), e.manifest.version.c_str(),
                    e.manifest.entry.c_str(), e.manifest.plugins.size(),
                    e.manifest.modshop.size(), static_cast<int>(e.manifest.load_order),
                    vise::mod_package::detail::path_to_utf8(e.root).c_str());
        for (const auto& p : e.manifest.plugins)
            std::printf("  plugin: %s\n", p.c_str());
        for (const auto& m : e.manifest.modshop)
            std::printf("  modshop: %s\n", m.c_str());
    }
    return scan.invalid.empty() && !scan.active.empty() ? 0 : 1;
}
