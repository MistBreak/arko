#include "arko/win/start_failure.h"

#include <iostream>
#include <set>
#include <string>

namespace {

using namespace arko_win::start_failure;

int failures = 0;

void Expect(bool held, const std::string& what) {
  if (!held) {
    std::cerr << "FAIL " << what << "\n";
    ++failures;
  }
}

std::wstring LibraryText(uint32_t error, const std::wstring& log) {
  return DialogText(LibraryReason(error), Advice(Kind::kLibrary, error), log);
}

bool Has(const std::wstring& text, const std::wstring& part) {
  return text.find(part) != std::wstring::npos;
}

void TestOnlyPolicyCodesSayWindowsBlockedArko() {
  const std::set<uint32_t> blocked = {786,  1260, 4551, 4556, 4557,
                                      4558, 4559, 4580, 4581, 4582};
  for (uint32_t error = 0; error <= 16000; ++error) {
    const std::string name = "error " + std::to_string(error);
    const std::wstring text = LibraryText(error, L"");
    const bool policy = blocked.count(error) == 1;
    Expect(BlockedByPolicy(error) == policy, name + " is sorted");
    Expect(Has(text, L"(Windows error " + std::to_wstring(error) + L")"),
           name + " is shown");
    Expect(Has(text, L"Windows blocked Arko because of a security policy") ==
               policy,
           name + " says who blocked it");
    Expect(Has(text, L"Installing Arko again won't help.") == policy,
           name + " says installing again won't help");
    Expect(Has(text, L"usually fixes this") == (!policy && error != 577),
           name + " suggests installing again");
    Expect(!Has(text, L"urn off") && !Has(text, L"isable"),
           name + " never suggests switching protection off");
  }
}

void TestEveryOtherCodeKeepsItsText() {
  Expect(LibraryText(5, L"C:\\Logs\\launch.log") ==
             L"Arko couldn't start.\n\nArko's app library could not be "
             L"loaded (Windows error 5).\n\nInstalling Arko again from "
             L"mistbreak.github.io/arko usually fixes this. The details are in "
             L"C:\\Logs\\launch.log.",
         "a load error keeps its text");
  Expect(LibraryText(126, L"") ==
             L"Arko couldn't start.\n\nA file Arko needs is missing from its "
             L"folder (Windows error 126).\n\nInstalling Arko again from "
             L"mistbreak.github.io/arko usually fixes this.",
         "a missing file keeps its text");
}

void TestAFileWindowsCannotVerifyCanBeDamagedOrBlocked() {
  Expect(LibraryText(577, L"") ==
             L"Arko couldn't start.\n\nWindows couldn't verify Arko's app "
             L"library. The file may be damaged, or a security policy on this "
             L"PC may be blocking it (Windows error 577).\n\nIf installing "
             L"Arko again from mistbreak.github.io/arko doesn't help, see "
             L"https://mistbreak.github.io/arko/docs/windows-blocked for what you can do.",
         "577 names both causes");
}

void TestThePolicyTextIsWhole() {
  Expect(LibraryText(4551, L"C:\\Logs\\launch.log") ==
             L"Arko couldn't start.\n\nWindows blocked Arko because of a "
             L"security policy on this PC, such as Smart App Control or one "
             L"set by your organization (Windows error 4551).\n\nInstalling "
             L"Arko again won't help. See "
             L"https://mistbreak.github.io/arko/docs/windows-blocked for what you can do. "
             L"The details are in C:\\Logs\\launch.log.",
         "the policy text reads as written");
}

void TestOnlyALibraryThatCannotBeUsedSuggestsInstallingAgain() {
  const auto refused = [](const std::wstring& log) {
    return DialogText(L"Arko is already open (code 1).",
                      Advice(Kind::kRefused, 1), log);
  };
  Expect(refused(L"") ==
             L"Arko couldn't start.\n\nArko is already open (code 1).",
         "a refusal shows only its reason");
  Expect(refused(L"C:\\Logs\\launch.log") ==
             L"Arko couldn't start.\n\nArko is already open (code 1).\n\n"
             L"The details are in C:\\Logs\\launch.log.",
         "a refusal still names the log");
  Expect(Advice(Kind::kMismatch, 0) == kInstallAgain,
         "a library of another version suggests installing again");
}

void TestTheRecordHoldsOnlyTheKindTheCodeAndTheBlock() {
  Expect(Record(Kind::kLibrary, 4551) ==
             "{\"kind\":\"library\",\"code\":4551,\"blockedByPolicy\":true}\n",
         "a blocked library is recorded");
  Expect(Record(Kind::kLibrary, 126) ==
             "{\"kind\":\"library\",\"code\":126,\"blockedByPolicy\":false}\n",
         "a missing library is recorded");
  Expect(Record(Kind::kMismatch, 0) ==
             "{\"kind\":\"mismatch\",\"code\":0,\"blockedByPolicy\":false}\n",
         "a mismatch is recorded");
  Expect(Record(Kind::kRefused, 1260) ==
             "{\"kind\":\"refused\",\"code\":1260,\"blockedByPolicy\":false}\n",
         "a refusal code is never read as a Windows error");
}

}

int main() {
  TestOnlyPolicyCodesSayWindowsBlockedArko();
  TestEveryOtherCodeKeepsItsText();
  TestAFileWindowsCannotVerifyCanBeDamagedOrBlocked();
  TestThePolicyTextIsWhole();
  TestOnlyALibraryThatCannotBeUsedSuggestsInstallingAgain();
  TestTheRecordHoldsOnlyTheKindTheCodeAndTheBlock();
  if (failures) {
    return 1;
  }
  std::cout << "start_failure_test passed\n";
  return 0;
}
