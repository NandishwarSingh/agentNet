// Loaded by node before Command Code itself (src/guard.simp). Code from the
// worker's home never runs inside the program, which may read the login: not
// a provider module that a settings file names, not a package cached there,
// not an add-on. A worker's code can write all of those. Its mods and plugins
// are off already (--safe-mode).
import { realpathSync } from "node:fs";
import * as nodeModule from "node:module";
import { fileURLToPath, pathToFileURL } from "node:url";

if (typeof nodeModule.registerHooks !== "function") {
  console.error("Error: agentNet needs Node 22.15 or newer to run Command Code safely; this is " + process.version);
  process.exit(1);
}
const home = realpathSync.native(process.env.HOME);
const real = realpathSync.native;
const inHome = (path) => {
  // on this file system names that differ in case are one file
  const p = path.toLowerCase();
  const h = home.toLowerCase();
  return p === h || p.startsWith(h + "/");
};
const refuse = (what) => {
  throw new Error("agentNet doesn't load code from the worker's home into the program: " + what);
};

nodeModule.registerHooks({
  resolve(specifier, context, next) {
    const found = next(specifier, context);
    if (found.url.startsWith("node:")) return found;
    if (!found.url.startsWith("file:")) refuse(found.url.slice(0, 80));
    const path = real(fileURLToPath(found.url));
    if (inHome(path)) refuse(path);
    // the file that was looked at, not a link that can change by now
    const url = pathToFileURL(path);
    const from = new URL(found.url);
    url.search = from.search;
    url.hash = from.hash;
    return { ...found, url: url.href };
  },
});

const dlopen = process.dlopen;
process.dlopen = function (module, filename, ...rest) {
  const path = real(filename);
  if (inHome(path)) refuse(path);
  return dlopen.call(this, module, path, ...rest);
};
