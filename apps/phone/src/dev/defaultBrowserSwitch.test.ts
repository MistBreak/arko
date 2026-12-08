import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path: string) => readFileSync(new URL(path, import.meta.url), "utf8");
const project = read("../../ios/Arko.xcodeproj/project.pbxproj");
const info = read("../../ios/Arko/Info.plist");
const entitlements = (name: string) => read(`../../ios/Config/${name}`);
const WEB_BROWSER = "com.apple.developer.web-browser";

test("the iPhone app ships with the default browser on, now that Apple granted the web-browser entitlement", () => {
  const switches = [...project.matchAll(/ARKO_DEFAULT_BROWSER = (\w+);/g)].map((match) => match[1]);
  assert.ok(switches.length >= 2, "Debug and Release both set ARKO_DEFAULT_BROWSER");
  assert.deepEqual([...new Set(switches)], ["YES"], "every configuration builds with ARKO_DEFAULT_BROWSER = YES");
  assert.equal(entitlements("Arko.entitlements").includes(WEB_BROWSER), false, "the NO build never claims the web-browser entitlement");
});

test("one build setting turns on the entitlement and the Info.plist key together, so the app is never half on", () => {
  assert.match(project, /ARKO_ENTITLEMENTS_NO = Config\/Arko\.entitlements;/);
  assert.match(project, /ARKO_ENTITLEMENTS_YES = "Config\/Arko-DefaultBrowser\.entitlements";/);
  const signing = [...project.matchAll(/CODE_SIGN_ENTITLEMENTS = (.+);/g)].map((match) => match[1]!.replaceAll('"', ""));
  assert.ok(signing.includes("$(ARKO_ENTITLEMENTS_$(ARKO_DEFAULT_BROWSER))"), "the app target picks its entitlements from ARKO_DEFAULT_BROWSER");
  assert.match(info, /<key>ArkoDefaultBrowser<\/key>\s*<string>\$\(ARKO_DEFAULT_BROWSER\)<\/string>/, "DefaultBrowserStatus.isOffered reads the same setting");
  const granted = entitlements("Arko-DefaultBrowser.entitlements");
  assert.match(granted, new RegExp(`<key>${WEB_BROWSER}</key>\\s*<true/>`));
  assert.equal(granted.replace(new RegExp(`\\s*<key>${WEB_BROWSER}</key>\\s*<true/>`), ""), entitlements("Arko.entitlements"), "the two files differ only by the web-browser entitlement");
});

test("the app asks for nothing Apple refuses in a default browser", () => {
  const refused = [
    "NSPhotoLibraryUsageDescription",
    "NSLocationAlwaysUsageDescription",
    "NSLocationAlwaysAndWhenInUseUsageDescription",
    "NSHomeKitUsageDescription",
    "NSBluetoothAlwaysUsageDescription",
    "NSBluetoothPeripheralUsageDescription",
    "NSHealthShareUsageDescription",
    "NSHealthUpdateUsageDescription",
  ];
  assert.deepEqual(refused.filter((key) => info.includes(`<key>${key}</key>`)), []);
  assert.match(info, /<key>NSPhotoLibraryAddUsageDescription<\/key>/, "saving images keeps its add-only access");
});

test("the app already declares http and https, which iOS requires of a default browser", () => {
  assert.match(info, /<array>\s*<string>http<\/string>\s*<string>https<\/string>\s*<\/array>/);
});
