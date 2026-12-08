#include <cassert>
#include <cstdio>

#include "arko/linux/ac_linux_component_extension_policy.h"

namespace policy = arkocore::linux_app::component_extension;

void TestCanonicalPaths() {
  assert(policy::IsCanonical("/"));
  assert(policy::IsCanonical("/opt/arko/lib/arko/Resources/Extensions"));
  assert(!policy::IsCanonical(""));
  assert(!policy::IsCanonical("opt/arko"));
  assert(!policy::IsCanonical("/opt/arko/"));
  assert(!policy::IsCanonical("/opt//arko"));
  assert(!policy::IsCanonical("/opt/./arko"));
  assert(!policy::IsCanonical("/opt/../arko"));
  assert(!policy::IsCanonical("/opt/arko/.."));
  assert(!policy::IsCanonical("/opt/arko/."));
}

void TestContainment() {
  const char* folder = "/opt/arko/lib/arko/Resources/Extensions";
  assert(policy::InsideFolder(folder,
                              "/opt/arko/lib/arko/Resources/Extensions/ublock"));
  assert(policy::InsideFolder(
      folder, "/opt/arko/lib/arko/Resources/Extensions/ublock/nested"));
  assert(!policy::InsideFolder(folder, folder));
  assert(!policy::InsideFolder(folder,
                               "/opt/arko/lib/arko/Resources/Extensions2/x"));
  assert(!policy::InsideFolder(folder,
                               "/opt/arko/lib/arko/Resources/extensions/x"));
  assert(!policy::InsideFolder(folder, "/home/someone/ublock"));
  assert(!policy::InsideFolder(
      folder, "/opt/arko/lib/arko/Resources/Extensions/../../../../etc"));
  assert(!policy::InsideFolder(
      folder, "/opt/arko/lib/arko/Resources/Extensions/./ublock"));
  assert(!policy::InsideFolder(
      folder, "/opt/arko/lib/arko/Resources/Extensions//ublock"));
  assert(!policy::InsideFolder("/", "/etc"));
  assert(!policy::InsideFolder("", "/etc"));
  assert(!policy::InsideFolder("relative/Extensions", "relative/Extensions/x"));
}

void TestManifestPlacement() {
  const char* root = "/opt/arko/lib/arko/Resources/Extensions/ublock";
  assert(policy::IsManifestOf(
      root, "/opt/arko/lib/arko/Resources/Extensions/ublock/manifest.json"));
  assert(!policy::IsManifestOf(
      root,
      "/opt/arko/lib/arko/Resources/Extensions/ublock/sub/manifest.json"));
  assert(!policy::IsManifestOf(root, "/home/someone/manifest.json"));
  assert(!policy::IsManifestOf(
      root, "/opt/arko/lib/arko/Resources/Extensions/ublock/Manifest.json"));
  assert(!policy::IsManifestOf("/", "//manifest.json"));
  assert(!policy::IsManifestOf("", "/manifest.json"));
  assert(policy::kManifestLimit == 1024 * 1024);
}

int main() {
  TestCanonicalPaths();
  TestContainment();
  TestManifestPlacement();
  std::puts("ok");
  return 0;
}
