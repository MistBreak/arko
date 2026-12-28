#include "arko/win/profiles.h"

#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "arko/desktop/ac_desktop_profile_ops.h"
#include "base/functional/bind.h"
#include "arko/win/private_sessions.h"
#include "chrome/browser/arko/ac_profile_deletion.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"

namespace arko_win {

namespace {

constexpr char kDirectoryPrefix[] = "Arko ";
constexpr char kEscape = '_';
constexpr char kHexDigits[] = "0123456789abcdef";

bool KeptAsIs(char c) {
  return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-';
}

int HexValue(char c) {
  if (c >= '0' && c <= '9') {
    return c - '0';
  }
  if (c >= 'a' && c <= 'f') {
    return c - 'a' + 10;
  }
  return -1;
}

std::optional<std::string> ProfileDirectory(std::string_view name) {
  if (name.empty()) {
    return std::string();
  }
  std::string directory(kDirectoryPrefix);
  for (char c : name) {
    if (KeptAsIs(c)) {
      directory.push_back(c);
    } else {
      const unsigned char byte = static_cast<unsigned char>(c);
      directory.push_back(kEscape);
      directory.push_back(kHexDigits[byte >> 4]);
      directory.push_back(kHexDigits[byte & 0xf]);
    }
  }
  return directory;
}

std::optional<std::string> UnescapedDirectory(std::string_view directory) {
  std::string name;
  for (size_t i = 0; i < directory.size(); ++i) {
    const char c = directory[i];
    if (KeptAsIs(c)) {
      name.push_back(c);
      continue;
    }
    if (c != kEscape || i + 2 >= directory.size()) {
      return std::nullopt;
    }
    const int high = HexValue(directory[i + 1]);
    const int low = HexValue(directory[i + 2]);
    if (high < 0 || low < 0) {
      return std::nullopt;
    }
    name.push_back(static_cast<char>(high * 16 + low));
    i += 2;
  }
  return name;
}

std::string DecodedProfileDirectory(std::string_view directory) {
  if (!directory.starts_with(kDirectoryPrefix)) {
    return std::string();
  }
  const std::string_view escaped = directory.substr(sizeof(kDirectoryPrefix) - 1);
  return UnescapedDirectory(escaped).value_or(std::string(escaped));
}

std::string NormalizedName(std::string_view name,
                           std::string_view empty_original) {
  const size_t at = name.find('@');
  const std::string_view original =
      at == std::string_view::npos ? name : name.substr(at + 1);
  if (!original.empty() || empty_original.empty()) {
    return std::string(name);
  }
  std::string normalized;
  if (at != std::string_view::npos) {
    normalized.push_back('@');
  }
  normalized.append(empty_original);
  return normalized;
}

}

ProfileName ParseProfileName(std::string_view name,
                             std::string_view empty_original) {
  const std::string normalized = NormalizedName(name, empty_original);
  const auto parsed = arko::desktop::ParseDesktopProfile(
      normalized, base::BindRepeating(&ProfileDirectory));
  return parsed ? ProfileName{parsed->directory, parsed->off_the_record}
                : ProfileName();
}

base::FilePath ProfilePath(const ProfileName& name) {
  ProfileManager* manager = g_browser_process->profile_manager();
  return arko::desktop::DesktopProfilePath(
      manager, {name.directory, name.off_the_record});
}

void WithProfile(std::string_view name,
                 base::OnceCallback<void(Profile*)> callback,
                 std::string_view empty_original) {
  ResolveProfile(name, true, std::move(callback), empty_original);
}

void ResolveProfile(std::string_view name,
                    bool create_otr_if_needed,
                    base::OnceCallback<void(Profile*)> callback,
                    std::string_view empty_original) {
  const std::string normalized = NormalizedName(name, empty_original);
  PrivateSessions::Get();
  arko::desktop::ResolveDesktopProfile(
      normalized, create_otr_if_needed, std::move(callback),
      base::BindRepeating(&ProfileDirectory), std::string(name));
}

Profile* FindLoadedProfile(std::string_view name,
                           std::string_view empty_original) {
  ProfileManager* manager =
      g_browser_process ? g_browser_process->profile_manager() : nullptr;
  if (!manager) {
    return nullptr;
  }
  const std::string normalized = NormalizedName(name, empty_original);
  const std::optional<arko::desktop::ParsedDesktopProfile> parsed =
      arko::desktop::ParseDesktopProfile(
          normalized, base::BindRepeating(&ProfileDirectory));
  if (!parsed) {
    return nullptr;
  }
  const base::FilePath path =
      arko::desktop::DesktopProfilePath(manager, *parsed);
  Profile* loaded = manager->GetProfileByPath(path);
  if (!loaded || loaded->ShutdownStarted() ||
      arko::IsProfileDeletionPending(path)) {
    return nullptr;
  }
  if (!parsed->off_the_record) {
    return loaded;
  }
  if (PrivateSessions::Get()->IsReleased(name)) {
    return nullptr;
  }
  Profile* otr = loaded->GetPrimaryOTRProfile(false);
  if (!otr || otr->ShutdownStarted() || PrivateSessions::Get()->IsEnding(otr)) {
    return nullptr;
  }
  return otr;
}

std::string NameOfProfile(Profile* profile) {
  return arko::desktop::DesktopNameOfProfile(
      profile, base::BindRepeating(&DecodedProfileDirectory), "private@");
}

std::string NameOfProfilePath(const base::FilePath& path) {
  return arko::desktop::DesktopNameOfProfilePath(
      path, base::BindRepeating(&DecodedProfileDirectory));
}

arko::desktop::ProfileDirectoryFn ProfileDirectoryMapping() {
  return base::BindRepeating(&ProfileDirectory);
}

std::optional<std::string> DirectoryOfAppFolder(std::string_view folder) {
  constexpr std::string_view kAppPrefix = "Profile ";
  return folder.starts_with(kAppPrefix)
             ? ProfileDirectory(folder.substr(kAppPrefix.size()))
             : std::nullopt;
}

arko::desktop::ProfileDisplayNameFn ProfileDisplayNames() {
  return base::BindRepeating(&DecodedProfileDirectory);
}

}
