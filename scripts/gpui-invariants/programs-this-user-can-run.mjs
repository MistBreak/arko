import assert from "node:assert/strict";
import { test } from "node:test";
import { files, production, read } from "../lib/gpui-source.mjs";

const keepsTheBits = {
  "crates/arko-app/src/plugins/official/archive.rs": "copies the mode an archive gives a file",
  "crates/arko-app/src/plugins/official/tree.rs": "seals a plugin's files with the mode they have",
  "crates/arko-app/src/plugins/programs/tree.rs": "copies a program's mode into the store",
  "crates/arko-app/src/plugins/programs/os/platform/unix.rs": "checks the mode of a file Arko sealed itself",
  "crates/arko-app/src/linux_updates.rs": "asks what sudo can run, which is root's to start",
  "crates/arko-fs/src/beneath.rs": "records a file's mode in its stamp",
  "crates/arko-fs/src/fs_modes.rs": "records a file's mode in a plugin's pin",
};
const asksForFolders = ["crates/arko-app/src/file_arms/paths/unix.rs", "crates/arko-app/src/file_arms/paths/unix.rs", "crates/arko-app/src/shared_folders/unix.rs"];
const readsBits = /&\s*(?:0o0?[01]{1,3}\b|libc::S_IX)/g;
const asksDirectly = /\bX_OK\b/g;

test("a program is picked by whether this user can start it, never by any execute bit (#18606)", () => {
  const sources = files("crates", (path) => path.endsWith(".rs") && !/\/tests\/|\/tests\.rs$|_tests\.rs$/.test(path)).map((path) => [path, production(read(path))]);
  const holding = (pattern) => sources.flatMap(([path, code]) => [...code.matchAll(pattern)].map(() => path)).sort();
  assert.deepEqual(holding(readsBits), Object.keys(keepsTheBits).sort(), "0o641 has an execute bit its owner can't use: ask arko_fs::fs_modes::is_runnable_file");
  assert.deepEqual(holding(asksDirectly), [...asksForFolders, "crates/arko-fs/src/fs_modes/unix.rs"].sort(), "ask arko_fs::fs_modes::is_runnable_file, which also wants a regular file");
  assert.match(read("crates/arko-fs/src/fs_modes/unix.rs"), /faccessat\([\s\S]{0,120}?X_OK,\s*libc::AT_EACCESS/, "it asks for the user Arko runs as");
});
